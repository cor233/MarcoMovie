// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Darwin
import Foundation
@testable import MarcoIOSCore
import XCTest

private final class V11LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T

    init(_ value: T) {
        self.storage = value
    }

    var value: T {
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
    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private enum V11MockOutcome {
    case data(Data, statusCode: Int = 200, headers: [String: String] = [:], delaySeconds: TimeInterval = 0)
    case text(String, statusCode: Int = 200, headers: [String: String] = [:], delaySeconds: TimeInterval = 0)
    case fail(URLError.Code, delaySeconds: TimeInterval = 0)
    case hang
}

private final class V11MockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> V11MockOutcome)?
    private static var recordedURLs: [String] = []

    private let cancelLock = NSLock()
    private var isStopped = false

    static func reset(handler newHandler: ((URLRequest) -> V11MockOutcome)?) {
        lock.lock()
        handler = newHandler
        recordedURLs.removeAll()
        lock.unlock()
    }

    static func recordedRequestURLs() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedURLs
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let currentHandler: ((URLRequest) -> V11MockOutcome)?
        Self.lock.lock()
        if let abs = request.url?.absoluteString {
            Self.recordedURLs.append(abs)
        }
        currentHandler = Self.handler
        Self.lock.unlock()

        let outcome = currentHandler?(request) ?? .fail(.cannotFindHost)
        switch outcome {
        case .hang:
            // Intentionally never respond until cancelled, simulating a blackholed utun/GFW socket.
            return
        case .fail(let code, let delay):
            let deliver = { [weak self] in
                guard let self = self, !self.wasStopped() else { return }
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
        cancelLock.lock()
        isStopped = true
        cancelLock.unlock()
    }

    private func wasStopped() -> Bool {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        return isStopped
    }

    private func deliverData(_ data: Data, statusCode: Int, headers: [String: String], delay: TimeInterval) {
        let deliver = { [weak self] in
            guard let self = self, !self.wasStopped(), let url = self.request.url else { return }
            let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: data)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: deliver)
        } else {
            deliver()
        }
    }
}

final class V11VpnToggleResilienceTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        V11MockURLProtocol.reset(handler: nil)
        NetworkPathTransitionCoordinator.shared.restoreLiveSamplingForTesting()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
    }

    override func tearDownWithError() throws {
        V11MockURLProtocol.reset(handler: nil)
        NetworkPathTransitionCoordinator.shared.restoreLiveSamplingForTesting()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        try super.tearDownWithError()
    }

    private func makeMockSession(timeout: TimeInterval = 5.0) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V11MockURLProtocol.self]
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 2
        return URLSession(configuration: cfg)
    }

    // MARK: - 1. Global Network Transition Hub & Full-Stack <10ms URLSession / Pool Rotation

    func testVpnToggleCoordinatorAndFullStackSessionRotation() async throws {
        // 1A. Tunnel interface classification filters out iOS built-in fe80:: system utun interfaces
        let systemOnlyRecords: [InterfaceAddressRecord] = [
            InterfaceAddressRecord(name: "en0", flags: UInt32(IFF_UP), family: AF_INET, address: "203.0.113.25"),
            InterfaceAddressRecord(name: "utun0", flags: UInt32(IFF_UP), family: AF_INET6, address: "fe80::1"),
            InterfaceAddressRecord(name: "utun1", flags: UInt32(IFF_UP), family: AF_INET6, address: "fe80::2"),
            InterfaceAddressRecord(name: "utun2", flags: 0, family: AF_INET, address: "198.18.0.1"), // IFF_UP == 0
        ]
        XCTAssertEqual(
            NetworkPathTransitionCoordinator.classifyActiveTunnelInterfaces(records: systemOnlyRecords),
            [],
            "Clean device link-local system utun interfaces and down tunnels must not be flagged as active VPN"
        )

        let vpnActiveRecords = systemOnlyRecords + [
            InterfaceAddressRecord(name: "utun4", flags: UInt32(IFF_UP), family: AF_INET, address: "198.18.0.1"),
            InterfaceAddressRecord(name: "ipsec0", flags: UInt32(IFF_UP), family: AF_INET6, address: "fd00::42"),
            InterfaceAddressRecord(name: "ppp0", flags: UInt32(IFF_UP), family: AF_INET, address: "10.8.0.2"),
            InterfaceAddressRecord(name: "tun0", flags: UInt32(IFF_UP), family: AF_INET, address: "10.0.0.2"),
            InterfaceAddressRecord(name: "tap0", flags: UInt32(IFF_UP), family: AF_INET, address: "10.0.1.2"),
        ]
        XCTAssertEqual(
            NetworkPathTransitionCoordinator.classifyActiveTunnelInterfaces(records: vpnActiveRecords),
            ["ipsec0", "ppp0", "tap0", "tun0", "utun4"]
        )

        // 1B. CFNetworkCopySystemProxySettings dictionary fingerprinting
        let parsedProxy = NetworkPathTransitionCoordinator.parseSystemProxySettings([
            "HTTPEnable": 1,
            "HTTPProxy": "127.0.0.1",
            "HTTPPort": 7890,
            "SOCKSEnable": 1,
            "SOCKSProxy": "127.0.0.1",
            "SOCKSPort": 7891,
            "__SCOPED__": [
                "utun4": [
                    "HTTPSEnable": 1,
                    "HTTPSProxy": "127.0.0.1",
                    "HTTPSPort": 7890,
                ],
            ],
        ])
        XCTAssertTrue(parsedProxy.hasActiveProxy)
        XCTAssertTrue(parsedProxy.fingerprint.contains("http=127.0.0.1:7890"))
        XCTAssertTrue(parsedProxy.fingerprint.contains("socks=127.0.0.1:7891"))
        XCTAssertTrue(parsedProxy.scopedInterfaces.contains("utun4"))

        // 1C. Transition classification
        let vpnOnSnap = NetworkEnvironmentSnapshot(
            isSatisfied: true,
            activeTunnelInterfaces: ["utun4"],
            primaryInterfaceNames: ["en0:wifi"],
            proxyFingerprint: "http=127.0.0.1:7890",
            hasActiveSystemProxy: true
        )
        let vpnOffSnap = NetworkEnvironmentSnapshot(
            isSatisfied: true,
            activeTunnelInterfaces: [],
            primaryInterfaceNames: ["en0:wifi"],
            proxyFingerprint: "none",
            hasActiveSystemProxy: false
        )
        let cellularSnap = NetworkEnvironmentSnapshot(
            isSatisfied: true,
            activeTunnelInterfaces: [],
            primaryInterfaceNames: ["pdp_ip0:cellular"],
            proxyFingerprint: "none",
            hasActiveSystemProxy: false
        )
        XCTAssertEqual(NetworkPathTransitionCoordinator.classifyTransition(from: vpnOnSnap, to: vpnOffSnap), .vpnTurnedOff)
        XCTAssertEqual(NetworkPathTransitionCoordinator.classifyTransition(from: vpnOffSnap, to: vpnOnSnap), .vpnTurnedOn)
        XCTAssertEqual(NetworkPathTransitionCoordinator.classifyTransition(from: vpnOffSnap, to: cellularSnap), .interfaceChanged)

        // 1D. End-to-end full-stack rotation on VPN ON -> OFF across shared services & clients
        let coord = NetworkPathTransitionCoordinator.shared
        coord.resetForTesting(initialSnapshot: vpnOnSnap, resetGeneration: false)
        defer { coord.restoreLiveSamplingForTesting() }

        let resilient = ResilientHttpClient(networkCoordinator: coord)
        let cmsClient = CmsClient(networkCoordinator: coord)
        let catpaw = CatpawSourceHost(networkCoordinator: coord)
        let pythonHost = PythonSourceHost(networkCoordinator: coord)
        let logoService = StylizedTitleLogoService()

        let resilientBefore = resilient.primarySessionIdentityForTesting
        let cmsSessionBefore = cmsClient.sessionIdentityForTesting
        let cmsGenBefore = cmsClient.resilientClientGenerationForTesting
        let doubanBefore = CuratedDiscoveryService.sharedDoubanSessionIdentityForTesting
        let logoApiBefore = StylizedTitleLogoService.sharedApiSessionIdentityForTesting
        let logoBingBefore = StylizedTitleLogoService.sharedBingSessionIdentityForTesting
        let catpawSessionBefore = await catpaw.sessionIdentityForTesting()
        let catpawResetBefore = await catpaw.networkResetCountForTesting()
        let pythonResetBefore = await pythonHost.networkResetCountForTesting()
        let genBefore = coord.networkGeneration

        let observedNotification = V11LockedBox<(kind: String, generation: UInt64)?>(nil)
        let token = NotificationCenter.default.addObserver(
            forName: .marcoNetworkEnvironmentDidChange,
            object: coord,
            queue: nil
        ) { note in
            let kind = note.userInfo?["kind"] as? String ?? ""
            let gen = note.userInfo?["generation"] as? UInt64 ?? 0
            observedNotification.value = (kind, gen)
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let rotateStart = CFAbsoluteTimeGetCurrent()
        let event = coord.simulateTransitionForTesting(to: vpnOffSnap, trigger: "unit_vpn_off")
        let syncElapsed = CFAbsoluteTimeGetCurrent() - rotateStart

        let emitted = try XCTUnwrap(event, "VPN ON -> OFF must emit a transition event")
        XCTAssertEqual(emitted.kind, .vpnTurnedOff)
        XCTAssertEqual(emitted.generation, genBefore + 1)
        XCTAssertEqual(coord.networkGeneration, genBefore + 1)
        XCTAssertFalse(coord.isVpnOrProxyActive)
        XCTAssertLessThan(syncElapsed, 0.25, "Synchronous URLSession rotation must complete immediately (<10ms target)")

        XCTAssertNotEqual(resilient.primarySessionIdentityForTesting, resilientBefore, "ResilientHttpClient primarySession must rotate")
        XCTAssertFalse(resilient.isPreferDirectForTesting, "preferDirect must reset to false on transition")
        XCTAssertGreaterThanOrEqual(resilient.lastInvalidatedSessionCountForTesting, 1)

        XCTAssertNotEqual(cmsClient.sessionIdentityForTesting, cmsSessionBefore, "CmsClient URLSession must rotate")
        XCTAssertGreaterThan(cmsClient.resilientClientGenerationForTesting, cmsGenBefore)

        XCTAssertNotEqual(CuratedDiscoveryService.sharedDoubanSessionIdentityForTesting, doubanBefore, "CuratedDiscoveryService Douban session must rotate")
        XCTAssertNotEqual(StylizedTitleLogoService.sharedApiSessionIdentityForTesting, logoApiBefore, "StylizedTitleLogoService API session must rotate")
        XCTAssertNotEqual(StylizedTitleLogoService.sharedBingSessionIdentityForTesting, logoBingBefore, "StylizedTitleLogoService Bing session must rotate")
        _ = logoService

        // Allow async actor pool resets for CatPaw & Python hosts to settle
        try await Task.sleep(nanoseconds: 80_000_000)
        let catpawSessionAfter = await catpaw.sessionIdentityForTesting()
        let catpawResetAfter = await catpaw.networkResetCountForTesting()
        let pythonResetAfter = await pythonHost.networkResetCountForTesting()
        XCTAssertNotEqual(catpawSessionAfter, catpawSessionBefore, "CatpawSourceHost loopback URLSession must rotate")
        XCTAssertGreaterThan(catpawResetAfter, catpawResetBefore)
        XCTAssertGreaterThan(pythonResetAfter, pythonResetBefore)

        let notePayload = try XCTUnwrap(observedNotification.value)
        XCTAssertEqual(notePayload.kind, NetworkTransitionKind.vpnTurnedOff.rawValue)
        XCTAssertEqual(notePayload.generation, emitted.generation)
    }

    // MARK: - 2. 198.18.0.0/15 Fake-IP Detection, Dead Tunnel Errors & VPN-Off Timeout DoH Escape

    func testFakeIpDetectionDeadTunnelErrorsAndVpnOffTimeoutDohEscape() async throws {
        // 2A. RFC 2544 198.18.0.0/15 Fake-IP range recognition (Clash / Shadowrocket)
        for fake in ["198.18.0.1", "198.18.128.42", "198.19.0.1", "198.19.255.254", "::ffff:198.18.0.9"] {
            XCTAssertTrue(DohResolver.isFakeIp(fake), "\(fake) must be classified as Fake-IP")
            XCTAssertTrue(ResilientHttpClient.isFakeIpAddress(fake), "\(fake) must be classified as Fake-IP")
            XCTAssertTrue(DohResolver.isPoisonedIp(fake, forHost: "cms.source.test"), "\(fake) must be rejected by DoH sanitizer")
        }
        for real in ["198.17.255.254", "198.20.0.1", "223.5.5.5", "119.29.29.29", "93.184.216.34"] {
            XCTAssertFalse(DohResolver.isFakeIp(real), "\(real) must NOT be classified as Fake-IP")
        }

        // 2B. Domestic DoH providers include AliDNS 223.5.5.5 and DNSPod 119.29.29.29 HTTP-DNS parser
        let domesticBootstraps = Set(DohResolver.domesticProviders.map(\.bootstrapIp))
        XCTAssertTrue(domesticBootstraps.contains("223.5.5.5"))
        XCTAssertTrue(domesticBootstraps.contains("119.29.29.29"))

        var dnspodComps = URLComponents()
        dnspodComps.scheme = "http"
        dnspodComps.host = "119.29.29.29"
        dnspodComps.path = "/d"
        let dnspodBase = try XCTUnwrap(dnspodComps.url)
        let queryUrl = try XCTUnwrap(DohResolver.buildDnspodHttpDnsQueryUrl(base: dnspodBase, name: "cms.example.test"))
        XCTAssertTrue(queryUrl.absoluteString.contains("dn=cms.example.test"))
        XCTAssertTrue(queryUrl.absoluteString.contains("ttl=1"))

        let parsedDnspod = DohResolver.parseDnspodHttpDnsResponse(
            Data("198.18.0.5;93.184.216.34;1.1.1.1,180".utf8),
            queriedName: "cms.example.test"
        )
        XCTAssertEqual(parsedDnspod.map(\.ip), ["93.184.216.34", "1.1.1.1"], "DNSPod parser must strip 198.18.x.x Fake-IPs and return real IPs")
        XCTAssertEqual(parsedDnspod.first?.ttl, 180)

        // 2C. Dead tunnel & POSIX errno classification + V8 isDnsResolutionError compatibility
        let target = URL(string: "https://cms.marco.test/api.php/provide/vod/")!
        let deadErrors: [Error] = [
            POSIXError(.ENETDOWN),
            POSIXError(.ENETUNREACH),
            POSIXError(.EADDRNOTAVAIL),
            POSIXError(.ECONNRESET),
            URLError(.networkConnectionLost),
            NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [
                NSLocalizedDescriptionKey: "Connection to 198.18.0.42:443 timed out",
            ]),
        ]
        for err in deadErrors {
            XCTAssertTrue(
                ResilientHttpClient.isDeadTunnelOrProxyError(targetUrl: target, error: err),
                "Expected dead tunnel/Fake-IP classification for \(err)"
            )
        }
        XCTAssertFalse(
            ResilientHttpClient.isDnsResolutionError(URLError(.cannotConnectToHost)),
            "V8 invariant: isDnsResolutionError must remain false for .cannotConnectToHost"
        )
        XCTAssertTrue(ResilientHttpClient.isStaleFakeIpTimeoutOrConnectError(URLError(.timedOut)))
        XCTAssertTrue(ResilientHttpClient.isStaleFakeIpTimeoutOrConnectError(URLError(.cannotConnectToHost)))

        // 2D. VPN-OFF stale Fake-IP `-1001 TimedOut` automatically escapes via DohResolver.resolveViaDohOnly -> real IP
        let isolatedCoord = NetworkPathTransitionCoordinator(enableSystemMonitor: false)
        isolatedCoord.resetForTesting(
            initialSnapshot: NetworkEnvironmentSnapshot(
                isSatisfied: true,
                activeTunnelInterfaces: [],
                primaryInterfaceNames: ["en0:wifi"],
                proxyFingerprint: "none",
                hasActiveSystemProxy: false
            ),
            resetGeneration: true
        )

        let dohQueriedHosts = V11LockedBox<[String]>([])
        let directFetchedIps = V11LockedBox<[String]>([])
        let mockDoh = DohResolver(
            systemLookup: { _ in [] },
            dohQuery: { endpointUrl, _ in
                let queried = URLComponents(url: endpointUrl, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "name" || $0.name == "dn" })?.value ?? ""
                if !queried.isEmpty {
                    dohQueriedHosts.withLock { $0.append(queried) }
                }
                let json = #"{"Status":0,"Answer":[{"name":"\#(queried)","type":1,"TTL":120,"data":"93.184.216.34"}]}"#
                return Data(json.utf8)
            },
            directIpFetch: { req, ips, _ in
                directFetchedIps.withLock { $0.append(contentsOf: ips) }
                let resp = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
                )!
                return (Data(#"{"ok":true,"source":"doh_direct_ip"}"#.utf8), resp)
            },
            providers: [DohResolver.DohProvider(endpoint: "https://doh-mock.test/resolve", bootstrapIp: "223.5.5.5", isDomestic: true)]
        )

        V11MockURLProtocol.reset { _ in
            // Simulates iOS mDNSResponder returning stale 198.18.x.x Fake-IP after VPN turns off -> -1001 TimedOut
            .fail(.timedOut)
        }
        let session = makeMockSession(timeout: 2.0)
        defer { session.invalidateAndCancel() }

        let client = ResilientHttpClient(
            session: session,
            dohResolver: mockDoh,
            requestTimeout: 2.0,
            resourceTimeout: 4.0,
            networkCoordinator: isolatedCoord
        )

        var escapedComps = URLComponents()
        escapedComps.scheme = "https"
        escapedComps.host = "stale-fakeip-site.cdn.org"
        escapedComps.path = "/api.php/provide/vod/"
        escapedComps.query = "ac=list"
        let escapedUrl = try XCTUnwrap(escapedComps.url)
        let (data, http, _) = try await client.send(URLRequest(url: escapedUrl), retryWithDoh: true)
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertTrue(String(data: data, encoding: .utf8)?.contains("doh_direct_ip") == true)
        XCTAssertTrue(dohQueriedHosts.value.contains("stale-fakeip-site.cdn.org"), "VPN-off -1001 timeout must invoke DoH resolution")
        XCTAssertEqual(directFetchedIps.value, ["93.184.216.34"], "Must connect directly to real public IP resolved via DoH")
    }

    // MARK: - 3. TMDB 3.2s VPN-Off Fast Probe, Non-Blocking Race Gate & V25 3-Strike Circuit Breaker

    func testTmdbVpnOffFastCircuitBreakerAndAutoResetOnTransition() async throws {
        XCTAssertEqual(TmdbNetworkCoordinator.noVpnDirectProbeTimeoutSeconds, 3.2, accuracy: 0.001)

        let isolatedCoord = NetworkPathTransitionCoordinator(enableSystemMonitor: false)
        isolatedCoord.resetForTesting(
            initialSnapshot: NetworkEnvironmentSnapshot(
                isSatisfied: true,
                activeTunnelInterfaces: [],
                primaryInterfaceNames: ["en0:wifi"],
                proxyFingerprint: "none",
                hasActiveSystemProxy: false
            ),
            resetGeneration: true
        )

        let tmdbCoord = TmdbNetworkCoordinator(
            enablePathMonitor: false,
            allowDohFallbackWithCustomProtocol: false,
            networkCoordinator: isolatedCoord
        )
        tmdbCoord.setMirrorOverrides(apiMirror: "", imageMirror: "")

        let mediaBackupHits = V11LockedBox<Int>(0)
        V11MockURLProtocol.reset { req in
            let host = req.url?.host?.lowercased() ?? ""
            if host == "media.themoviedb.org" {
                mediaBackupHits.withLock { $0 += 1 }
            }
            // Simulate completely blackholed overseas image.tmdb.org / media.themoviedb.org after VPN turned off
            return .hang
        }

        let session = makeMockSession(timeout: 15.0)
        defer { session.invalidateAndCancel() }

        let probeStart = CFAbsoluteTimeGetCurrent()
        let firstResult = await tmdbCoord.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/w500/v11_vpn_off_poster.jpg",
            preferredSize: .card,
            session: session,
            hasConfiguredApiKey: false
        )
        let firstElapsed = CFAbsoluteTimeGetCurrent() - probeStart

        XCTAssertNil(firstResult, "Hung image.tmdb.org must time out and return nil so PosterImageLoader falls back to Douban")
        XCTAssertLessThan(firstElapsed, 8.5, "Unstructured 3.2s VPN-off primary + backup probes must NOT block on 15s hung sockets")
        XCTAssertEqual(mediaBackupHits.value, 1, "V17 VPN-off image probe attempts media.themoviedb.org backup once within timeout budget before recording strike")
        XCTAssertEqual(tmdbCoord.consecutiveFailureCount(for: .image), 1, "First VPN-off timeout must record strike 1 of 3")
        XCTAssertTrue(tmdbCoord.isImageLikelyReachable(), "Single timeout must leave .image breaker closed under V25 3-strike policy")

        // Strikes 2 & 3 under continuous VPN-off failures trip the .image circuit breaker
        V11MockURLProtocol.reset { _ in .fail(.timedOut) }
        let strike2Result = await tmdbCoord.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/w500/v11_vpn_off_strike2.jpg",
            preferredSize: .card,
            session: session,
            hasConfiguredApiKey: false
        )
        XCTAssertNil(strike2Result)
        XCTAssertEqual(tmdbCoord.consecutiveFailureCount(for: .image), 2)
        XCTAssertTrue(tmdbCoord.isImageLikelyReachable(), "2nd consecutive timeout must still keep .image breaker closed")

        let strike3Result = await tmdbCoord.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/w500/v11_vpn_off_strike3.jpg",
            preferredSize: .card,
            session: session,
            hasConfiguredApiKey: false
        )
        XCTAssertNil(strike3Result)
        XCTAssertEqual(tmdbCoord.consecutiveFailureCount(for: .image), TmdbNetworkCoordinator.circuitBreakerFailureThreshold)
        XCTAssertFalse(tmdbCoord.isImageLikelyReachable(), "3rd consecutive VPN-off timeout must trip .image circuit breaker")

        // Subsequent card requesting image.tmdb.org must short-circuit in 0ms without touching the network
        let beforeSecondCount = V11MockURLProtocol.recordedRequestURLs().count
        let secondStart = CFAbsoluteTimeGetCurrent()
        let secondResult = await tmdbCoord.fetchImageData(
            rawUrl: "https://image.tmdb.org/t/p/w500/v11_second_card.jpg",
            preferredSize: .card,
            session: session,
            hasConfiguredApiKey: false
        )
        let secondElapsed = CFAbsoluteTimeGetCurrent() - secondStart
        XCTAssertNil(secondResult)
        XCTAssertLessThan(secondElapsed, 0.1, "Circuit-broken image.tmdb.org must short-circuit immediately (~0ms)")
        XCTAssertEqual(V11MockURLProtocol.recordedRequestURLs().count, beforeSecondCount, "Short-circuited request must not hit network")

        // Re-enabling VPN must automatically reset both the consecutive failure counter and TMDB circuit breaker
        isolatedCoord.simulateTransitionForTesting(
            to: NetworkEnvironmentSnapshot(
                isSatisfied: true,
                activeTunnelInterfaces: ["utun4"],
                primaryInterfaceNames: ["en0:wifi"],
                proxyFingerprint: "http=127.0.0.1:7890",
                hasActiveSystemProxy: true
            ),
            trigger: "unit_vpn_restored"
        )
        XCTAssertEqual(tmdbCoord.consecutiveFailureCount(for: .image), 0, "Network/VPN transition must reset consecutive .image failure counter")
        XCTAssertTrue(tmdbCoord.isImageLikelyReachable(), "Network/VPN transition must auto-reset TMDB circuit breaker")
    }

    // MARK: - 4. CmsClient Unstructured Timeout, GitHub Mirror Race & Bounded switchDepot Budget

    func testCmsClientUnstructuredTimeoutGitHubMirrorRaceAndDepotBudget() async throws {
        // 4A. Unstructured marcoWithHardTimeout never waits for non-cooperative hung child work
        let leakedContBox = V11LockedBox<CheckedContinuation<Int, Error>?>(nil)
        defer {
            if let pending = leakedContBox.withLock({ box -> CheckedContinuation<Int, Error>? in
                let c = box
                box = nil
                return c
            }) {
                pending.resume(throwing: CancellationError())
            }
        }
        let uncoopStart = CFAbsoluteTimeGetCurrent()
        do {
            let _: Int = try await marcoWithHardTimeout(
                seconds: 0.2,
                timeoutError: MarcoError.networkFailure("hard_timeout_hit")
            ) {
                // Non-cooperative delay ignoring Task cancellation
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int, Error>) in
                    leakedContBox.value = cont
                }
            }
            XCTFail("Expected hard timeout error")
        } catch {
            let elapsed = CFAbsoluteTimeGetCurrent() - uncoopStart
            XCTAssertTrue(error.localizedDescription.contains("hard_timeout_hit"))
            XCTAssertLessThan(elapsed, 0.8, "Unstructured hard timeout must return immediately at deadline")
        }

        // 4B. GitHub config mirror URL expansion for raw, gist, and github.com /blob/
        let rawGhUrl = "https://raw.githubusercontent.com/marco-org/depot-repo/main/config.json"
        XCTAssertTrue(CmsClient.isGitHubConfigUrl(rawGhUrl))
        let rawMirrors = CmsClient.buildGitHubMirrorUrls(for: rawGhUrl)
        XCTAssertGreaterThanOrEqual(rawMirrors.count, 3)
        XCTAssertTrue(rawMirrors.contains(where: { $0.contains("jsdelivr.net/gh/marco-org/depot-repo@main/config.json") }))

        let blobGhUrl = "https://github.com/marco-org/depot-repo/blob/main/sub/line.json"
        XCTAssertTrue(CmsClient.isGitHubConfigUrl(blobGhUrl))
        let blobMirrors = CmsClient.buildGitHubMirrorUrls(for: blobGhUrl)
        XCTAssertTrue(blobMirrors.contains(where: { $0.contains("jsdelivr.net/gh/marco-org/depot-repo@main/sub/line.json") }))

        var gistComps = URLComponents()
        gistComps.scheme = "https"
        gistComps.host = "gist.githubusercontent.com"
        gistComps.path = "/tester/123456/raw/tv.json"
        let gistUrl = try XCTUnwrap(gistComps.url?.absoluteString)
        XCTAssertTrue(CmsClient.isGitHubConfigUrl(gistUrl))
        XCTAssertFalse(CmsClient.buildGitHubMirrorUrls(for: gistUrl).isEmpty)

        // 4C. VPN-OFF fetchConfig on raw.githubusercontent.com races mirrors concurrently and wins when direct hangs
        let isolatedCoord = NetworkPathTransitionCoordinator(enableSystemMonitor: false)
        isolatedCoord.resetForTesting(
            initialSnapshot: NetworkEnvironmentSnapshot(
                isSatisfied: true,
                activeTunnelInterfaces: [],
                primaryInterfaceNames: ["en0:wifi"],
                proxyFingerprint: "none",
                hasActiveSystemProxy: false
            ),
            resetGeneration: true
        )

        let mirrorPayload = #"{"sites":[{"key":"mirror_ok","name":"镜像极速源","type":1,"api":"https://mirror-site.test/api.php/provide/vod/"}]}"#
        V11MockURLProtocol.reset { req in
            let host = req.url?.host?.lowercased() ?? ""
            if host == "raw.githubusercontent.com" {
                return .hang
            }
            if host.contains("jsdelivr.net") {
                return .text(mirrorPayload, statusCode: 200, delaySeconds: 0.05)
            }
            return .hang
        }

        let mockSession = makeMockSession(timeout: 10.0)
        defer { mockSession.invalidateAndCancel() }
        let cmsClient = CmsClient(
            timeoutSeconds: 6.0,
            session: mockSession,
            networkCoordinator: isolatedCoord
        )

        let fetchStart = CFAbsoluteTimeGetCurrent()
        let fetched = try await cmsClient.fetchConfig(
            from: rawGhUrl,
            timeoutOverride: 3.5,
            concurrentUaRace: true
        )
        let fetchElapsed = CFAbsoluteTimeGetCurrent() - fetchStart
        XCTAssertLessThan(fetchElapsed, 1.5, "GitHub mirror race must succeed immediately while direct raw.githubusercontent.com hangs")
        XCTAssertEqual(fetched.config.sites.first?.key, "mirror_ok")

        // 4D. resolveDepotSwitch respects tightened budget (maxRequests: 6, totalTimeoutSeconds: 6.0, perRequestTimeoutSeconds: 3.5)
        //     and aborts cleanly on hung depot endpoints instead of spinning for 60s.
        V11MockURLProtocol.reset { _ in .hang }
        let hungDepot = CmsDepot(name: "挂死测试仓", url: "https://hung-depot.test/tv.json")
        let switchStart = CFAbsoluteTimeGetCurrent()
        do {
            _ = try await cmsClient.resolveDepotSwitch(
                hungDepot,
                existingDepots: [hungDepot],
                warehouseUrl: "https://hung-warehouse.test/dc.json",
                maxRequests: 6,
                totalTimeoutSeconds: 0.6,
                perRequestTimeoutSeconds: 0.4,
                concurrentUaRace: true
            )
            XCTFail("Expected hung depot switch to fail within bounded budget")
        } catch {
            let elapsed = CFAbsoluteTimeGetCurrent() - switchStart
            XCTAssertLessThan(elapsed, 1.5, "resolveDepotSwitch must fail promptly at totalTimeoutSeconds instead of spinning")
        }
    }
}
