// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// V20 Comprehensive Core Verification Suite:
// 1. Version & Dynamic Emby/Plex Client Version + PlaybackPreferences EDR Toggle Backward Compat
// 2. HdrCompositeDecision Pure Function & macOS Alignment (P3/non-P3, Thermal Hable, Experimental EDR, DV5)
// 3. AI Lab Strict Ed25519 Gate (apiKey/oauth/localNoAuth) + AiProviderInstance BYOK & OAuth
//    + AiOAuthRefreshSingleFlight + 401 Single Retry + OpenRouter PKCE + Copilot Device Flow
//    + Terms Risk Confirmation Gate + Secret Redaction
// 4. Anime Poster & ClearLogo Artwork (AnimeContextResolver mc1 vs an1, 1.2s Selection Window,
//    Tencent Vision Width/Promo Guard, TMDB zh>ja>null>en, Japanese Kana/Shinjitai OCR Matching,
//    Bilibili Season Explicit Logos, an1 Cache Isolation)

import CryptoKit
import Foundation
import XCTest
@testable import MarcoIOSCore

// MARK: - Isolated Thread-Safe Test Utilities

private final class V20LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T

    init(_ initial: T) {
        self.storage = initial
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

private final class V20MockURLProtocol: URLProtocol, @unchecked Sendable {
    struct MockResponse {
        let statusCode: Int
        let headers: [String: String]
        let body: Data

        static func json(
            _ object: Any,
            statusCode: Int = 200,
            headers: [String: String] = [:]
        ) -> MockResponse {
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
            var merged = headers
            if merged["Content-Type"] == nil {
                merged["Content-Type"] = "application/json; charset=utf-8"
            }
            return MockResponse(statusCode: statusCode, headers: merged, body: data)
        }
    }

    private static let handlerLock = NSLock()
    private static var requestHandler: ((URLRequest) -> MockResponse)?

    static func setHandler(_ handler: ((URLRequest) -> MockResponse)?) {
        handlerLock.lock()
        requestHandler = handler
        handlerLock.unlock()
    }

    static func reset() {
        setHandler(nil)
    }

    static func readBody(from request: URLRequest) -> Data {
        if let direct = request.httpBody, !direct.isEmpty {
            return direct
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    static func parseFormParameters(from data: Data) -> [String: String] {
        let bodyStr = String(decoding: data, as: UTF8.self)
        var comps = URLComponents()
        comps.percentEncodedQuery = bodyStr
        var out: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            out[item.name] = item.value ?? ""
        }
        return out
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.handlerLock.lock()
        let handler = Self.requestHandler
        Self.handlerLock.unlock()

        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = handler?(request) ?? MockResponse(statusCode: 404, headers: [:], body: Data())
        let http = HTTPURLResponse(
            url: url,
            statusCode: response.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: response.headers
        )!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        if !response.body.isEmpty {
            client?.urlProtocol(self, didLoad: response.body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - V20 Test Suite

final class V20HdrAiOAuthAndAnimeArtworkTests: XCTestCase {

    override func tearDown() {
        V20MockURLProtocol.reset()
        super.tearDown()
    }

    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [V20MockURLProtocol.self]
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }

    private func makeIsolatedStorage(prefix: String = "v20") throws -> (IOSStorageManager, InMemoryKeychainStore, URL) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("marco_\(prefix)_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let keychain = InMemoryKeychainStore()
        let storage = IOSStorageManager(storageDirectory: tempDir, keychain: keychain)
        return (storage, keychain, tempDir)
    }

    private func cleanupStorage(_ storage: IOSStorageManager, tempDir: URL) {
        storage.flushPendingDiskWrites()
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func unlockAiServiceForTesting(_ aiService: AiService) throws {
        let privateKey = Curve25519.Signing.PrivateKey()
        let publicKeyHex = privateKey.publicKey.rawRepresentation
            .map { String(format: "%02x", $0) }
            .joined()
        aiService.labPasscodePublicKeyHex = publicKeyHex
        let token = try AiLabPasscodeVerifier.signForTesting(
            payload: [
                "v": 1,
                "tag": "v20-unit-test",
                "plat": "ios",
                "exp_oauth": true,
            ],
            privateKey: privateKey
        )
        let verified = try aiService.saveLabPasscode(token, publicKeyHex: publicKeyHex)
        XCTAssertTrue(verified.isValid)
        XCTAssertTrue(aiService.isLabUnlocked())
    }

    // MARK: - 1. Version & Dynamic Emby/Plex Client Version + PlaybackPreferences

    func testDynamicClientAppVersionAndEmbyAuthorizationHeader() {
        let version = ExternalMediaLibraryDispatcher.clientAppVersion
        XCTAssertFalse(version.isEmpty, "clientAppVersion must never be empty")
        XCTAssertNotEqual(version, "0.8.0", "clientAppVersion must not stay pinned to stale 0.8.0")

        let bundled = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if bundled.isEmpty {
            XCTAssertEqual(version, "0.8.12", "CLI/unit-test fallback must resolve to 0.8.12")
        } else {
            XCTAssertEqual(version, bundled)
        }

        let authHeader = ExternalMediaLibraryDispatcher.embyAuthorizationHeader(
            deviceId: "v20-ipad-pro",
            token: "emby-session-token-1"
        )
        XCTAssertTrue(authHeader.contains("Version=\"\(version)\""))
        if bundled.isEmpty {
            XCTAssertTrue(authHeader.contains("Version=\"0.8.12\""))
        }
        XCTAssertFalse(authHeader.contains("Version=\"0.8.0\""))
        XCTAssertTrue(authHeader.contains("DeviceId=\"v20-ipad-pro\""))
        XCTAssertTrue(authHeader.contains("Token=\"emby-session-token-1\""))

        let anonHeader = ExternalMediaLibraryDispatcher.embyAuthorizationHeader(deviceId: "   ", token: "")
        XCTAssertTrue(anonHeader.contains("DeviceId=\"marco-ios-v12\""))
        XCTAssertFalse(anonHeader.contains("Token="))
    }

    func testPlaybackPreferencesExperimentalHdr10NativeEdrDefaultLegacyDecodeAndRoundTrip() throws {
        let defaults = PlaybackPreferences()
        XCTAssertFalse(
            defaults.experimentalHdr10NativeEdr,
            "experimentalHdr10NativeEdr must default to false (macOS-aligned BT.2390 default)"
        )

        let legacyJson = Data(
            #"{"skipIntroSec":45,"hdrToneMapping":"bt.2390","iosEngineMode":"mpv"}"#.utf8
        )
        let decodedLegacy = try JSONDecoder().decode(PlaybackPreferences.self, from: legacyJson)
        XCTAssertFalse(
            decodedLegacy.experimentalHdr10NativeEdr,
            "Legacy PlaybackPreferences JSON missing experimentalHdr10NativeEdr must decode as false"
        )
        XCTAssertEqual(decodedLegacy.skipIntroSec, 45)
        XCTAssertEqual(decodedLegacy.hdrToneMapping, .bt2390)

        let enabledPrefs = PlaybackPreferences(experimentalHdr10NativeEdr: true)
        let encoded = try JSONEncoder().encode(enabledPrefs)
        let roundTripped = try JSONDecoder().decode(PlaybackPreferences.self, from: encoded)
        XCTAssertTrue(roundTripped.experimentalHdr10NativeEdr)
    }

    // MARK: - 2. HdrCompositeDecision Pure Function & macOS Alignment

    func testHdrCompositeDecisionDefaultNonDv5DisplayP3AndNonP3Alignment() {
        let p3Decision = HdrCompositeDecision.resolve(
            HdrCompositeInput(
                isDolbyVisionProfile5: false,
                isNativeGpuNextActive: false,
                isHdrSignal: true,
                supportsEdr: true,
                supportsDisplayP3: true,
                hasHalfFloatPipeline: true,
                preferredToneMapping: .auto,
                experimentalHdr10NativeEdr: false,
                isThermallyConstrained: false
            )
        )
        XCTAssertEqual(p3Decision.mpvTargetPrim, "display-p3")
        XCTAssertEqual(p3Decision.mpvTargetTrc, "srgb")
        XCTAssertEqual(p3Decision.mpvToneMapping, "bt.2390")
        XCTAssertEqual(p3Decision.mpvGamutMappingMode, "perceptual")
        XCTAssertEqual(p3Decision.mpvHdrComputePeak, "no")
        XCTAssertEqual(p3Decision.mpvTargetColorspaceHint, "no")
        XCTAssertEqual(p3Decision.pixelFormat, .bgra8Unorm)
        XCTAssertEqual(p3Decision.colorSpace, .displayP3)
        XCTAssertFalse(p3Decision.wantsExtendedDynamicRangeContent)
        XCTAssertEqual(p3Decision.shaderMode, 0)
        XCTAssertEqual(p3Decision.shaderOutputTransfer, 0)
        XCTAssertEqual(p3Decision.shaderGammaMode, 0.0)
        XCTAssertEqual(p3Decision.shaderSourcePrimaries, 1)
        XCTAssertEqual(p3Decision.shaderOutputGamut, 1)

        let srgbDecision = HdrCompositeDecision.resolve(
            HdrCompositeInput(
                isDolbyVisionProfile5: false,
                isNativeGpuNextActive: false,
                isHdrSignal: true,
                supportsEdr: false,
                supportsDisplayP3: false,
                hasHalfFloatPipeline: false,
                preferredToneMapping: .auto,
                experimentalHdr10NativeEdr: false,
                isThermallyConstrained: false
            )
        )
        XCTAssertEqual(srgbDecision.mpvTargetPrim, "bt.709")
        XCTAssertEqual(srgbDecision.mpvTargetTrc, "srgb")
        XCTAssertEqual(srgbDecision.mpvToneMapping, "bt.2390")
        XCTAssertEqual(srgbDecision.mpvGamutMappingMode, "perceptual")
        XCTAssertEqual(srgbDecision.mpvHdrComputePeak, "no")
        XCTAssertEqual(srgbDecision.pixelFormat, .bgra8Unorm)
        XCTAssertEqual(srgbDecision.colorSpace, .sRGB)
        XCTAssertFalse(srgbDecision.wantsExtendedDynamicRangeContent)
        XCTAssertEqual(srgbDecision.shaderMode, 0)
        XCTAssertEqual(srgbDecision.shaderOutputTransfer, 0)
        XCTAssertEqual(srgbDecision.shaderGammaMode, 0.0)
        XCTAssertEqual(srgbDecision.shaderSourcePrimaries, 0)
        XCTAssertEqual(srgbDecision.shaderOutputGamut, 0)
    }

    func testHdrCompositeDecisionThermalThrottlingStepsDownAutoToHable() {
        let throttledAuto = HdrCompositeDecision.resolve(
            HdrCompositeInput(
                isDolbyVisionProfile5: false,
                isHdrSignal: true,
                supportsEdr: true,
                supportsDisplayP3: true,
                hasHalfFloatPipeline: true,
                preferredToneMapping: .auto,
                experimentalHdr10NativeEdr: false,
                isThermallyConstrained: true
            )
        )
        XCTAssertEqual(throttledAuto.mpvToneMapping, "hable")
        XCTAssertEqual(throttledAuto.mpvHdrComputePeak, "no")
        XCTAssertEqual(throttledAuto.mpvGamutMappingMode, "perceptual")
        XCTAssertEqual(throttledAuto.mpvTargetPrim, "display-p3")
        XCTAssertEqual(throttledAuto.mpvTargetTrc, "srgb")

        let throttledExplicit = HdrCompositeDecision.resolve(
            HdrCompositeInput(
                isDolbyVisionProfile5: false,
                isHdrSignal: true,
                supportsEdr: true,
                supportsDisplayP3: true,
                hasHalfFloatPipeline: true,
                preferredToneMapping: .bt2446a,
                experimentalHdr10NativeEdr: false,
                isThermallyConstrained: true
            )
        )
        XCTAssertEqual(throttledExplicit.mpvToneMapping, "bt.2446a")
        XCTAssertEqual(throttledExplicit.mpvHdrComputePeak, "no")
    }

    func testHdrCompositeDecisionExperimentalHdr10NativeEdrAndGracefulFallback() {
        let edrOn = HdrCompositeDecision.resolve(
            HdrCompositeInput(
                isDolbyVisionProfile5: false,
                isNativeGpuNextActive: false,
                isHdrSignal: true,
                supportsEdr: true,
                supportsDisplayP3: true,
                hasHalfFloatPipeline: true,
                preferredToneMapping: .auto,
                experimentalHdr10NativeEdr: true,
                isThermallyConstrained: false
            )
        )
        XCTAssertEqual(edrOn.mpvTargetPrim, "bt.2020")
        XCTAssertEqual(edrOn.mpvTargetTrc, "pq")
        XCTAssertEqual(edrOn.mpvToneMapping, "clip")
        XCTAssertEqual(edrOn.mpvGamutMappingMode, "perceptual")
        XCTAssertEqual(edrOn.mpvHdrComputePeak, "no")
        XCTAssertEqual(edrOn.pixelFormat, .rgba16Float)
        XCTAssertEqual(edrOn.colorSpace, .extendedLinearDisplayP3)
        XCTAssertTrue(edrOn.wantsExtendedDynamicRangeContent)
        XCTAssertEqual(edrOn.shaderMode, 0)
        XCTAssertEqual(edrOn.shaderOutputTransfer, 1)
        XCTAssertEqual(edrOn.shaderGammaMode, 1.0)
        XCTAssertEqual(edrOn.shaderSourcePrimaries, 2)
        XCTAssertEqual(edrOn.shaderOutputGamut, 1)

        // Experimental EDR ON but non-EDR screen must gracefully fall back to 8-bit passthrough.
        let nonEdrFallback = HdrCompositeDecision.resolve(
            HdrCompositeInput(
                isDolbyVisionProfile5: false,
                isHdrSignal: true,
                supportsEdr: false,
                supportsDisplayP3: true,
                hasHalfFloatPipeline: true,
                preferredToneMapping: .auto,
                experimentalHdr10NativeEdr: true,
                isThermallyConstrained: false
            )
        )
        XCTAssertEqual(nonEdrFallback.pixelFormat, .bgra8Unorm)
        XCTAssertEqual(nonEdrFallback.colorSpace, .displayP3)
        XCTAssertFalse(nonEdrFallback.wantsExtendedDynamicRangeContent)
        XCTAssertEqual(nonEdrFallback.shaderOutputTransfer, 0)
        XCTAssertEqual(nonEdrFallback.mpvTargetPrim, "display-p3")
        XCTAssertEqual(nonEdrFallback.mpvTargetTrc, "srgb")

        // Missing half-float pipeline also gracefully falls back.
        let noHalfFloatFallback = HdrCompositeDecision.resolve(
            HdrCompositeInput(
                isDolbyVisionProfile5: false,
                isHdrSignal: true,
                supportsEdr: true,
                supportsDisplayP3: true,
                hasHalfFloatPipeline: false,
                preferredToneMapping: .auto,
                experimentalHdr10NativeEdr: true,
                isThermallyConstrained: false
            )
        )
        XCTAssertEqual(noHalfFloatFallback.pixelFormat, .bgra8Unorm)
        XCTAssertFalse(noHalfFloatFallback.wantsExtendedDynamicRangeContent)
        XCTAssertEqual(noHalfFloatFallback.shaderOutputTransfer, 0)
    }

    func testHdrCompositeDecisionDv5EdrAndRecoveryToHdr10() {
        let dv5Edr = HdrCompositeDecision.resolve(
            HdrCompositeInput(
                isDolbyVisionProfile5: true,
                isNativeGpuNextActive: false,
                isHdrSignal: true,
                supportsEdr: true,
                supportsDisplayP3: true,
                hasHalfFloatPipeline: true,
                preferredToneMapping: .auto,
                experimentalHdr10NativeEdr: false,
                isThermallyConstrained: false
            )
        )
        XCTAssertEqual(dv5Edr.mpvTargetPrim, "auto")
        XCTAssertEqual(dv5Edr.mpvTargetTrc, "auto")
        XCTAssertEqual(dv5Edr.mpvToneMapping, "clip")
        XCTAssertEqual(dv5Edr.mpvGamutMappingMode, "clip")
        XCTAssertEqual(dv5Edr.mpvHdrComputePeak, "no")
        XCTAssertEqual(dv5Edr.pixelFormat, .rgba16Float)
        XCTAssertEqual(dv5Edr.colorSpace, .extendedLinearDisplayP3)
        XCTAssertTrue(dv5Edr.wantsExtendedDynamicRangeContent)
        XCTAssertEqual(dv5Edr.shaderMode, 1)
        XCTAssertEqual(dv5Edr.shaderOutputTransfer, 1)
        XCTAssertEqual(dv5Edr.shaderGammaMode, 2.0)
        XCTAssertEqual(dv5Edr.shaderSourcePrimaries, 2)
        XCTAssertEqual(dv5Edr.shaderOutputGamut, 1)

        // Leaving DV5 -> standard HDR10 on Display P3 must restore explicit non-auto color targets.
        let restoredP3 = HdrCompositeDecision.resolve(
            HdrCompositeInput(
                isDolbyVisionProfile5: false,
                isNativeGpuNextActive: false,
                isHdrSignal: true,
                supportsEdr: true,
                supportsDisplayP3: true,
                hasHalfFloatPipeline: true,
                preferredToneMapping: .auto,
                experimentalHdr10NativeEdr: false,
                isThermallyConstrained: false
            )
        )
        XCTAssertEqual(restoredP3.mpvTargetPrim, "display-p3")
        XCTAssertEqual(restoredP3.mpvTargetTrc, "srgb")
        XCTAssertEqual(restoredP3.mpvToneMapping, "bt.2390")
        XCTAssertEqual(restoredP3.mpvGamutMappingMode, "perceptual")
        XCTAssertEqual(restoredP3.mpvHdrComputePeak, "no")
        XCTAssertEqual(restoredP3.shaderMode, 0)
        XCTAssertEqual(restoredP3.shaderOutputTransfer, 0)

        // Leaving DV5 -> standard HDR10 on non-P3 screen restores explicit bt.709 targets.
        let restoredBt709 = HdrCompositeDecision.resolve(
            HdrCompositeInput(
                isDolbyVisionProfile5: false,
                isNativeGpuNextActive: false,
                isHdrSignal: true,
                supportsEdr: false,
                supportsDisplayP3: false,
                hasHalfFloatPipeline: false,
                preferredToneMapping: .auto,
                experimentalHdr10NativeEdr: false,
                isThermallyConstrained: false
            )
        )
        XCTAssertEqual(restoredBt709.mpvTargetPrim, "bt.709")
        XCTAssertEqual(restoredBt709.mpvTargetTrc, "srgb")
        XCTAssertEqual(restoredBt709.mpvToneMapping, "bt.2390")
        XCTAssertEqual(restoredBt709.mpvGamutMappingMode, "perceptual")
        XCTAssertEqual(restoredBt709.mpvHdrComputePeak, "no")
    }

    func testHdrShaderExplicitTargetMappingsAndToneMappingComputePeak() {
        XCTAssertEqual(HdrCompositeDecision.shaderGammaMode(forExplicitTargetTrc: "pq"), 1.0)
        XCTAssertEqual(HdrCompositeDecision.shaderGammaMode(forExplicitTargetTrc: "st2084"), 1.0)
        XCTAssertEqual(HdrCompositeDecision.shaderGammaMode(forExplicitTargetTrc: "smpte2084"), 1.0)
        XCTAssertEqual(HdrCompositeDecision.shaderGammaMode(forExplicitTargetTrc: "linear"), 2.0)
        XCTAssertEqual(HdrCompositeDecision.shaderGammaMode(forExplicitTargetTrc: "hlg"), 3.0)
        XCTAssertEqual(HdrCompositeDecision.shaderGammaMode(forExplicitTargetTrc: "arib-std-b67"), 3.0)
        XCTAssertEqual(HdrCompositeDecision.shaderGammaMode(forExplicitTargetTrc: "srgb"), 0.0)
        XCTAssertEqual(HdrCompositeDecision.shaderGammaMode(forExplicitTargetTrc: "bt.1886"), 0.0)
        XCTAssertEqual(HdrCompositeDecision.shaderGammaMode(forExplicitTargetTrc: "gamma2.2"), 0.0)
        XCTAssertEqual(HdrCompositeDecision.shaderGammaMode(forExplicitTargetTrc: "auto"), 0.0)

        XCTAssertEqual(HdrCompositeDecision.shaderSourcePrimaries(forExplicitTargetPrim: "bt.2020"), 2)
        XCTAssertEqual(HdrCompositeDecision.shaderSourcePrimaries(forExplicitTargetPrim: "display-p3"), 1)
        XCTAssertEqual(HdrCompositeDecision.shaderSourcePrimaries(forExplicitTargetPrim: "dci-p3"), 1)
        XCTAssertEqual(HdrCompositeDecision.shaderSourcePrimaries(forExplicitTargetPrim: "apple"), 1)
        XCTAssertEqual(HdrCompositeDecision.shaderSourcePrimaries(forExplicitTargetPrim: "bt.709"), 0)
        XCTAssertEqual(HdrCompositeDecision.shaderSourcePrimaries(forExplicitTargetPrim: "auto"), 0)

        for mode in IosHdrToneMappingMode.allCases {
            XCTAssertEqual(
                mode.computePeak,
                "no",
                "Tone mapping mode \(mode.rawValue) must disable hdr-compute-peak for OpenGL ES 3.0 parity"
            )
        }

        let props = IosMpvProfile.buildMpvProperties(hdrToneMapping: .auto)
        XCTAssertEqual(props["hdr-compute-peak"], "no")
        XCTAssertEqual(props["gamut-mapping-mode"], "perceptual")
    }

    // MARK: - 3. AI Lab Strict Ed25519 Gate + AiProviderInstance BYOK & OAuth + Single-Flight

    func testAiLabStrictEd25519GateBlocksAllAuthModesAndPrivacySpaceRemainsHardBlocked() async throws {
        let (storage, _, tempDir) = try makeIsolatedStorage(prefix: "v20_ai_gate")
        defer { cleanupStorage(storage, tempDir: tempDir) }

        let networkCalls = V20LockedBox<Int>(0)
        V20MockURLProtocol.setHandler { request in
            networkCalls.withLock { $0 += 1 }
            let path = request.url?.path ?? ""
            if path.hasSuffix("/models") {
                return .json([
                    "data": [
                        ["id": "qwen2.5:7b", "owned_by": "ollama"],
                    ]
                ])
            }
            return .json([
                "choices": [
                    ["message": ["content": "OK unlocked"]]
                ],
                "usage": ["prompt_tokens": 6, "completion_tokens": 3],
            ])
        }

        let apiKeyInstance = AiProviderInstance(
            id: "gate-byok",
            name: "BYOK Gateway",
            presetId: "openai",
            protocolType: .openaiCompatible,
            authMode: .apiKey,
            baseUrl: "https://byok.marco.test/v1",
            model: "gpt-4o-mini",
            fastModel: "gpt-4o-mini"
        )
        let oauthInstance = AiProviderInstance(
            id: "gate-oauth",
            name: "OAuth Codex",
            presetId: "codex_oauth",
            protocolType: .openaiCompatible,
            authMode: .oauth,
            baseUrl: "https://api.openai.com/v1",
            model: "gpt-4o-mini",
            fastModel: "gpt-4o-mini",
            oauthProviderId: "codex"
        )
        let ollamaInstance = AiProviderInstance(
            id: "gate-ollama",
            name: "Local Ollama",
            presetId: "ollama",
            protocolType: .openaiCompatible,
            authMode: .localNoAuth,
            baseUrl: "http://127.0.0.1:11434/v1",
            model: "qwen2.5:7b",
            fastModel: "qwen2.5:7b"
        )

        storage.saveAiProviderInstances([apiKeyInstance, oauthInstance, ollamaInstance])
        try storage.setAiSecret("sk-test-gate-byok-key-001", forProfileId: apiKeyInstance.id)
        try storage.saveAiOAuthTokenBundle(
            AiOAuthTokenBundle(
                providerId: "codex",
                accessToken: "oauth-gate-access-token",
                refreshToken: "oauth-gate-refresh-token",
                expiresAtEpochSec: Int64(Date().timeIntervalSince1970) + 3600
            ),
            forInstanceId: oauthInstance.id
        )

        let aiService = AiService(storage: storage, session: makeMockSession())
        XCTAssertFalse(aiService.isLabUnlocked())

        // Layer 1 Hard Gate: locked passcode MUST reject ALL 3 auth modes (.apiKey, .oauth, .localNoAuth)
        for instance in [apiKeyInstance, oauthInstance, ollamaInstance] {
            storage.saveAiConfig(
                AiConfig(
                    enabled: true,
                    authMode: instance.authMode,
                    protocolType: instance.protocolType,
                    baseUrl: instance.baseUrl,
                    model: instance.model,
                    fastModel: instance.fastModel,
                    activeProfileId: instance.id
                )
            )

            do {
                _ = try await aiService.complete(systemPrompt: "sys", userPrompt: "ping")
                XCTFail("complete() must throw when Ed25519 passcode is locked for authMode=\(instance.authMode.rawValue)")
            } catch let error as MarcoError {
                guard case .unsupported = error else {
                    XCTFail("Expected MarcoError.unsupported, got \(error)")
                    return
                }
            }

            do {
                _ = try await aiService.fetchModels(for: instance)
                XCTFail("fetchModels() must throw when Ed25519 passcode is locked for authMode=\(instance.authMode.rawValue)")
            } catch let error as MarcoError {
                guard case .unsupported = error else {
                    XCTFail("Expected MarcoError.unsupported, got \(error)")
                    return
                }
            }

            do {
                _ = try await aiService.testConnectivity(for: instance)
                XCTFail("testConnectivity() must throw when Ed25519 passcode is locked for authMode=\(instance.authMode.rawValue)")
            } catch let error as MarcoError {
                guard case .unsupported = error else {
                    XCTFail("Expected MarcoError.unsupported, got \(error)")
                    return
                }
            }
        }
        XCTAssertEqual(networkCalls.value, 0, "Locked AI Lab gate must not fire any outbound HTTP request")

        // Unlock with ephemeral Ed25519 key -> local Ollama & BYOK requests succeed.
        try unlockAiServiceForTesting(aiService)
        storage.saveAiConfig(
            AiConfig(
                enabled: true,
                authMode: .localNoAuth,
                protocolType: .openaiCompatible,
                baseUrl: ollamaInstance.baseUrl,
                model: ollamaInstance.model,
                fastModel: ollamaInstance.fastModel,
                activeProfileId: ollamaInstance.id
            )
        )

        let completion = try await aiService.complete(systemPrompt: "sys", userPrompt: "hello")
        XCTAssertEqual(completion.text, "OK unlocked")

        let models = try await aiService.fetchModels(for: ollamaInstance)
        XCTAssertEqual(models.map(\.id), ["qwen2.5:7b"])

        let ping = try await aiService.testConnectivity(for: ollamaInstance)
        XCTAssertEqual(ping.resolvedModel, "qwen2.5:7b")
        XCTAssertEqual(ping.replyPreview, "OK unlocked")

        let callsBeforePrivacy = networkCalls.value
        XCTAssertEqual(callsBeforePrivacy, 3)

        // Privacy Space STILL hard-blocks all 3 entry points even after Ed25519 unlock.
        do {
            _ = try await aiService.complete(systemPrompt: "sys", userPrompt: "hello", isPrivateSpace: true)
            XCTFail("complete(isPrivateSpace: true) must remain hard-blocked even when unlocked")
        } catch let error as MarcoError {
            guard case .unsupported = error else {
                XCTFail("Expected MarcoError.unsupported, got \(error)")
                return
            }
        }

        do {
            _ = try await aiService.fetchModels(for: ollamaInstance, isPrivateSpace: true)
            XCTFail("fetchModels(isPrivateSpace: true) must remain hard-blocked even when unlocked")
        } catch let error as MarcoError {
            guard case .unsupported = error else {
                XCTFail("Expected MarcoError.unsupported, got \(error)")
                return
            }
        }

        do {
            _ = try await aiService.testConnectivity(for: ollamaInstance, isPrivateSpace: true)
            XCTFail("testConnectivity(isPrivateSpace: true) must remain hard-blocked even when unlocked")
        } catch let error as MarcoError {
            guard case .unsupported = error else {
                XCTFail("Expected MarcoError.unsupported, got \(error)")
                return
            }
        }
        XCTAssertEqual(networkCalls.value, callsBeforePrivacy, "Privacy Space must fire zero outbound requests")
    }

    func testAiProviderInstanceBackwardCompatBaseUrlResolutionAndKeychainIsolation() throws {
        // Legacy JSON missing appendV1Suffix, customUserAgent, oauthProviderId, oauthClientId, oauthTermsAcceptedAtMs
        let legacyJson = Data(
            """
            {
              "id": "legacy-inst-01",
              "name": "Legacy OpenAI Gateway",
              "presetId": "custom",
              "protocol": "openai_compatible",
              "authMode": "api_key",
              "baseUrl": "https://gateway.marco.test",
              "model": "gpt-4o-mini",
              "fastModel": "gpt-4o-mini"
            }
            """.utf8
        )
        let decoded = try JSONDecoder().decode(AiProviderInstance.self, from: legacyJson)
        XCTAssertEqual(decoded.id, "legacy-inst-01")
        XCTAssertTrue(decoded.appendV1Suffix)
        XCTAssertEqual(decoded.customUserAgent, "")
        XCTAssertEqual(decoded.oauthProviderId, "")
        XCTAssertEqual(decoded.oauthClientId, "")
        XCTAssertEqual(decoded.oauthTermsAcceptedAtMs, 0)

        // resolvedBaseUrlString(): append /v1 without duplicating existing /v1 or /v4
        XCTAssertEqual(decoded.resolvedBaseUrlString(), "https://gateway.marco.test/v1")

        let alreadyV1 = AiProviderInstance(
            id: "inst-v1",
            name: "Already V1",
            protocolType: .openaiCompatible,
            authMode: .apiKey,
            baseUrl: "https://gateway.marco.test/v1/",
            appendV1Suffix: true
        )
        XCTAssertEqual(alreadyV1.resolvedBaseUrlString(), "https://gateway.marco.test/v1")

        let bigModelV4 = AiProviderInstance(
            id: "inst-v4",
            name: "BigModel V4",
            protocolType: .openaiCompatible,
            authMode: .apiKey,
            baseUrl: "https://gateway.marco.test/api/paas/v4",
            appendV1Suffix: true
        )
        XCTAssertEqual(bigModelV4.resolvedBaseUrlString(), "https://gateway.marco.test/api/paas/v4")

        let rawNoSuffix = AiProviderInstance(
            id: "inst-raw",
            name: "No Auto V1",
            protocolType: .openaiCompatible,
            authMode: .apiKey,
            baseUrl: "https://gateway.marco.test/custom-openai/",
            appendV1Suffix: false
        )
        XCTAssertEqual(rawNoSuffix.resolvedBaseUrlString(), "https://gateway.marco.test/custom-openai")

        let anthropic = AiProviderInstance(
            id: "inst-anth",
            name: "Anthropic",
            protocolType: .anthropicMessages,
            authMode: .apiKey,
            baseUrl: "https://anthropic.marco.test/",
            appendV1Suffix: true
        )
        XCTAssertEqual(anthropic.resolvedBaseUrlString(), "https://anthropic.marco.test")

        // Per-instance Keychain isolation
        let instanceA = AiProviderInstance(id: "inst-alpha", name: "Alpha")
        let instanceB = AiProviderInstance(id: "inst-beta", name: "Beta")
        XCTAssertEqual(instanceA.secretKeychainKey, "marco_ai_profile_secret_inst-alpha")
        XCTAssertEqual(instanceB.secretKeychainKey, "marco_ai_profile_secret_inst-beta")
        XCTAssertNotEqual(instanceA.secretKeychainKey, instanceB.secretKeychainKey)
        XCTAssertEqual(instanceA.oauthTokenKeychainKey, "marco_ai_instance_oauth_inst-alpha")
        XCTAssertEqual(instanceB.oauthTokenKeychainKey, "marco_ai_instance_oauth_inst-beta")
        XCTAssertNotEqual(instanceA.oauthTokenKeychainKey, instanceB.oauthTokenKeychainKey)

        let (storage, _, tempDir) = try makeIsolatedStorage(prefix: "v20_kc_iso")
        defer { cleanupStorage(storage, tempDir: tempDir) }

        try storage.setAiSecret("sk-alpha-secret-111", forProfileId: instanceA.id)
        try storage.setAiSecret("sk-beta-secret-222", forProfileId: instanceB.id)
        try storage.saveAiOAuthTokenBundle(
            AiOAuthTokenBundle(providerId: "codex", accessToken: "tok-alpha", refreshToken: "ref-alpha"),
            forInstanceId: instanceA.id
        )
        try storage.saveAiOAuthTokenBundle(
            AiOAuthTokenBundle(providerId: "claude", accessToken: "tok-beta", refreshToken: "ref-beta"),
            forInstanceId: instanceB.id
        )

        XCTAssertEqual(storage.aiSecret(forProfileId: instanceA.id), "sk-alpha-secret-111")
        XCTAssertEqual(storage.aiSecret(forProfileId: instanceB.id), "sk-beta-secret-222")
        XCTAssertEqual(storage.aiOAuthTokenBundle(forInstanceId: instanceA.id)?.accessToken, "tok-alpha")
        XCTAssertEqual(storage.aiOAuthTokenBundle(forInstanceId: instanceB.id)?.accessToken, "tok-beta")

        storage.clearAiCredentials(forInstanceId: instanceA.id)
        XCTAssertEqual(storage.aiSecret(forProfileId: instanceA.id), "")
        XCTAssertNil(storage.aiOAuthTokenBundle(forInstanceId: instanceA.id))
        XCTAssertEqual(storage.aiSecret(forProfileId: instanceB.id), "sk-beta-secret-222")
        XCTAssertEqual(storage.aiOAuthTokenBundle(forInstanceId: instanceB.id)?.accessToken, "tok-beta")
    }

    func testByokFetchModelsCustomUserAgentAndTestConnectivity() async throws {
        let (storage, _, tempDir) = try makeIsolatedStorage(prefix: "v20_byok")
        defer { cleanupStorage(storage, tempDir: tempDir) }

        let capturedUserAgents = V20LockedBox<[String]>([])
        let capturedAuthHeaders = V20LockedBox<[String]>([])
        let capturedUrls = V20LockedBox<[String]>([])

        V20MockURLProtocol.setHandler { request in
            capturedUrls.withLock { $0.append(request.url?.absoluteString ?? "") }
            capturedUserAgents.withLock { $0.append(request.value(forHTTPHeaderField: "User-Agent") ?? "") }
            capturedAuthHeaders.withLock { $0.append(request.value(forHTTPHeaderField: "Authorization") ?? "") }

            if request.url?.path.hasSuffix("/models") == true {
                return .json([
                    "data": [
                        ["id": "gpt-4o-mini", "owned_by": "openai"],
                        ["id": "deepseek-chat", "name": "DeepSeek Chat", "owned_by": "deepseek"],
                        ["id": "gpt-4o-mini", "owned_by": "openai"], // duplicate must be deduplicated
                    ]
                ])
            }
            return .json([
                "choices": [
                    ["message": ["content": "OK ready"]]
                ],
                "usage": ["prompt_tokens": 5, "completion_tokens": 2],
            ])
        }

        let byokInstance = AiProviderInstance(
            id: "byok-custom-ua",
            name: "Private Gateway",
            presetId: "custom",
            protocolType: .openaiCompatible,
            authMode: .apiKey,
            baseUrl: "https://byok.marco.test",
            model: "deepseek-chat",
            fastModel: "gpt-4o-mini",
            appendV1Suffix: true,
            customUserAgent: "MarcoMovieCustomUA/0.8.1"
        )
        storage.saveAiProviderInstances([byokInstance])
        storage.saveAiConfig(
            AiConfig(
                enabled: true,
                authMode: .apiKey,
                protocolType: .openaiCompatible,
                baseUrl: byokInstance.baseUrl,
                model: byokInstance.model,
                fastModel: byokInstance.fastModel,
                activeProfileId: byokInstance.id
            )
        )
        try storage.setAiSecret("sk-test-byok-key-9001", forProfileId: byokInstance.id)

        let aiService = AiService(storage: storage, session: makeMockSession())
        try unlockAiServiceForTesting(aiService)

        let models = try await aiService.fetchModels(for: byokInstance)
        XCTAssertEqual(models.count, 2)
        XCTAssertEqual(models[0].id, "gpt-4o-mini")
        XCTAssertEqual(models[0].ownedBy, "openai")
        XCTAssertEqual(models[1].id, "deepseek-chat")
        XCTAssertEqual(models[1].displayName, "DeepSeek Chat")
        XCTAssertEqual(models[1].ownedBy, "deepseek")

        let connectivity = try await aiService.testConnectivity(for: byokInstance)
        XCTAssertEqual(connectivity.instanceName, "Private Gateway")
        XCTAssertEqual(connectivity.resolvedModel, "gpt-4o-mini")
        XCTAssertGreaterThanOrEqual(connectivity.latencyMs, 1)
        XCTAssertEqual(connectivity.replyPreview, "OK ready")

        XCTAssertEqual(
            capturedUrls.value,
            [
                "https://byok.marco.test/v1/models",
                "https://byok.marco.test/v1/chat/completions",
            ]
        )
        XCTAssertEqual(
            capturedUserAgents.value,
            ["MarcoMovieCustomUA/0.8.1", "MarcoMovieCustomUA/0.8.1"]
        )
        XCTAssertEqual(
            capturedAuthHeaders.value,
            ["Bearer sk-test-byok-key-9001", "Bearer sk-test-byok-key-9001"]
        )
    }

    func testAiOAuthRefreshSingleFlightCoalescesEightConcurrentCallers() async throws {
        let singleFlight = AiOAuthRefreshSingleFlight()
        let callCount = V20LockedBox<Int>(0)
        let expectedBundle = AiOAuthTokenBundle(
            providerId: "codex",
            accessToken: "fresh-single-flight-access",
            refreshToken: "fresh-single-flight-refresh",
            expiresAtEpochSec: 1_900_000_000,
            tokenType: "Bearer",
            scope: "openid profile",
            accountLabel: "v20@marco.test",
            apiBaseUrlOverride: "",
            updatedAtEpochSec: 1_899_996_400
        )

        let results: [AiOAuthTokenBundle] = try await withThrowingTaskGroup(of: AiOAuthTokenBundle.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    try await singleFlight.run(instanceId: "inst-1") {
                        callCount.withLock { $0 += 1 }
                        try await Task.sleep(nanoseconds: 80_000_000)
                        return expectedBundle
                    }
                }
            }
            var collected: [AiOAuthTokenBundle] = []
            collected.reserveCapacity(8)
            for try await bundle in group {
                collected.append(bundle)
            }
            return collected
        }

        XCTAssertEqual(callCount.value, 1, "8 concurrent refresh callers MUST execute the refresh closure strictly once")
        XCTAssertEqual(results.count, 8)
        for bundle in results {
            XCTAssertEqual(bundle, expectedBundle)
        }
        let remaining = await singleFlight.inFlightCount(for: "inst-1")
        XCTAssertEqual(remaining, 0, "Single-flight entry must be removed after completion")
    }

    func testOAuth401AutoRefreshSingleRetryAndPersistsRotatedBundle() async throws {
        let (storage, _, tempDir) = try makeIsolatedStorage(prefix: "v20_oauth_401")
        defer { cleanupStorage(storage, tempDir: tempDir) }

        let completionAuthHeaders = V20LockedBox<[String]>([])
        let refreshCount = V20LockedBox<Int>(0)
        let refreshFormParams = V20LockedBox<[String: String]>([:])

        V20MockURLProtocol.setHandler { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr == "https://auth.openai.com/oauth/token" {
                let body = V20MockURLProtocol.readBody(from: request)
                let params = V20MockURLProtocol.parseFormParameters(from: body)
                refreshFormParams.value = params
                refreshCount.withLock { $0 += 1 }
                return .json([
                    "access_token": "rotated-access-token-v2",
                    "refresh_token": "rotated-refresh-token-v2",
                    "expires_in": 3600,
                    "token_type": "Bearer",
                ])
            }
            if urlStr == "https://api.openai.com/v1/chat/completions" {
                let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
                completionAuthHeaders.withLock { $0.append(auth) }
                if auth == "Bearer stale-access-token-v1" {
                    return .json(["error": "token_expired"], statusCode: 401)
                }
                if auth == "Bearer rotated-access-token-v2" {
                    return .json([
                        "choices": [
                            ["message": ["content": "Refreshed completion succeeded"]]
                        ],
                        "usage": ["prompt_tokens": 12, "completion_tokens": 6],
                    ])
                }
            }
            return .json(["error": "unexpected_url"], statusCode: 404)
        }

        let codexInstance = AiProviderInstance(
            id: "inst-codex-401",
            name: "Codex Subscription",
            presetId: "codex_oauth",
            protocolType: .openaiCompatible,
            authMode: .codexOAuth,
            baseUrl: "https://api.openai.com/v1",
            model: "gpt-4o-mini",
            fastModel: "gpt-4o-mini",
            oauthProviderId: "codex",
            oauthTermsAcceptedAtMs: 1_750_000_000_000
        )
        storage.saveAiProviderInstances([codexInstance])
        storage.saveAiConfig(
            AiConfig(
                enabled: true,
                authMode: .codexOAuth,
                protocolType: .openaiCompatible,
                baseUrl: codexInstance.baseUrl,
                model: codexInstance.model,
                fastModel: codexInstance.fastModel,
                activeProfileId: codexInstance.id
            )
        )
        try storage.saveAiOAuthTokenBundle(
            AiOAuthTokenBundle(
                providerId: "codex",
                accessToken: "stale-access-token-v1",
                refreshToken: "initial-refresh-token-v1",
                expiresAtEpochSec: Int64(Date().timeIntervalSince1970) + 3600
            ),
            forInstanceId: codexInstance.id
        )

        let aiService = AiService(storage: storage, session: makeMockSession())
        try unlockAiServiceForTesting(aiService)

        let result = try await aiService.complete(systemPrompt: "sys", userPrompt: "hello")
        XCTAssertEqual(result.text, "Refreshed completion succeeded")
        XCTAssertEqual(refreshCount.value, 1, "401 must trigger exactly one OAuth refresh request")
        XCTAssertEqual(refreshFormParams.value["grant_type"], "refresh_token")
        XCTAssertEqual(refreshFormParams.value["refresh_token"], "initial-refresh-token-v1")
        XCTAssertEqual(
            completionAuthHeaders.value,
            [
                "Bearer stale-access-token-v1",
                "Bearer rotated-access-token-v2",
            ]
        )

        let persisted = storage.aiOAuthTokenBundle(forInstanceId: codexInstance.id)
        XCTAssertEqual(persisted?.accessToken, "rotated-access-token-v2")
        XCTAssertEqual(persisted?.refreshToken, "rotated-refresh-token-v2")
    }

    func testOpenRouterPkceS256AndKeyExchangeStorage() async throws {
        let (storage, _, tempDir) = try makeIsolatedStorage(prefix: "v20_openrouter")
        defer { cleanupStorage(storage, tempDir: tempDir) }

        let capturedExchangeBody = V20LockedBox<[String: Any]>([:])
        V20MockURLProtocol.setHandler { request in
            if request.url?.absoluteString == "https://openrouter.ai/api/v1/auth/keys" {
                let bodyData = V20MockURLProtocol.readBody(from: request)
                if let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] {
                    capturedExchangeBody.value = obj
                }
                return .json([
                    "key": "sk-or-v1-openrouter-pkce-test-key",
                    "user_id": "openrouter-user-42",
                ])
            }
            return .json(["error": "not_found"], statusCode: 404)
        }

        let coordinator = AiOAuthCoordinator(
            storage: storage,
            session: makeMockSession(),
            passcodeGate: { true },
            sleepProvider: { _ in }
        )

        let pkce = try coordinator.buildPkceRequest(
            provider: .openRouter,
            callbackUrl: "marcomovie://oauth/callback",
            termsRiskConfirmed: false
        )

        // Independent RFC 7636 S256 check: BASE64URL-NO-PAD(SHA256(ASCII(code_verifier)))
        let digest = SHA256.hash(data: Data(pkce.codeVerifier.utf8))
        let expectedChallenge = WebdavBindCrypto.encodeBase64UrlNoPad(Data(digest))
        XCTAssertEqual(pkce.codeChallenge, expectedChallenge)
        XCTAssertEqual(
            AiOAuthCoordinator.computeS256CodeChallenge(verifier: pkce.codeVerifier),
            expectedChallenge
        )
        XCTAssertEqual(pkce.authorizationUrl.host, "openrouter.ai")
        XCTAssertEqual(pkce.authorizationUrl.path, "/auth")

        let queryItems = URLComponents(url: pkce.authorizationUrl, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let queryMap = Dictionary(uniqueKeysWithValues: queryItems.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(queryMap["callback_url"], "marcomovie://oauth/callback")
        XCTAssertEqual(queryMap["code_challenge"], pkce.codeChallenge)
        XCTAssertEqual(queryMap["code_challenge_method"], "S256")

        let bundle = try await coordinator.completePkceAuthorization(
            request: pkce,
            callbackUrl: "marcomovie://oauth/callback?code=or-auth-code-777",
            instanceId: "inst-openrouter-1",
            termsRiskConfirmed: false
        )
        XCTAssertEqual(bundle.providerId, "openrouter")
        XCTAssertEqual(bundle.accessToken, "sk-or-v1-openrouter-pkce-test-key")
        XCTAssertEqual(bundle.accountLabel, "openrouter-user-42")

        XCTAssertEqual(capturedExchangeBody.value["code"] as? String, "or-auth-code-777")
        XCTAssertEqual(capturedExchangeBody.value["code_verifier"] as? String, pkce.codeVerifier)
        XCTAssertEqual(capturedExchangeBody.value["code_challenge_method"] as? String, "S256")

        // Persisted in per-instance Keychain both as OAuth token bundle and API secret
        XCTAssertEqual(
            storage.aiOAuthTokenBundle(forInstanceId: "inst-openrouter-1")?.accessToken,
            "sk-or-v1-openrouter-pkce-test-key"
        )
        XCTAssertEqual(
            storage.aiSecret(forProfileId: "inst-openrouter-1"),
            "sk-or-v1-openrouter-pkce-test-key"
        )
    }

    func testGitHubCopilotDeviceFlowPollingSessionExchangeAndCaching() async throws {
        let (storage, _, tempDir) = try makeIsolatedStorage(prefix: "v20_copilot")
        defer { cleanupStorage(storage, tempDir: tempDir) }

        let fixedNow = Date(timeIntervalSince1970: 1_760_000_000)
        let pollAttempts = V20LockedBox<Int>(0)
        let sessionExchanges = V20LockedBox<Int>(0)
        let capturedCopilotHeaders = V20LockedBox<[String: String]>([:])

        V20MockURLProtocol.setHandler { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr == "https://github.com/login/device/code" {
                return .json([
                    "device_code": "copilot-device-code-01",
                    "user_code": "MARC-2026",
                    "verification_uri": "https://github.com/login/device",
                    "expires_in": 900,
                    "interval": 1,
                ])
            }
            if urlStr == "https://github.com/login/oauth/access_token" {
                let attempt = pollAttempts.withLock { count -> Int in
                    count += 1
                    return count
                }
                if attempt == 1 {
                    return .json(["error": "authorization_pending"])
                }
                return .json([
                    "access_token": "ghu_marco_test_tok",
                    "token_type": "bearer",
                    "scope": "read:user",
                ])
            }
            if urlStr == "https://api.github.com/copilot_internal/v2/token" {
                let exchangeNum = sessionExchanges.withLock { count -> Int in
                    count += 1
                    return count
                }
                capturedCopilotHeaders.value = [
                    "Authorization": request.value(forHTTPHeaderField: "Authorization") ?? "",
                    "Editor-Version": request.value(forHTTPHeaderField: "Editor-Version") ?? "",
                    "Copilot-Integration-Id": request.value(forHTTPHeaderField: "Copilot-Integration-Id") ?? "",
                ]
                return .json([
                    "token": "tid=copilot-session-v\(exchangeNum)",
                    "expires_at": Int64(fixedNow.timeIntervalSince1970) + 1800,
                    "endpoints": [
                        "api": "https://api.githubcopilot.com",
                    ],
                ])
            }
            return .json(["error": "not_found"], statusCode: 404)
        }

        let coordinator = AiOAuthCoordinator(
            storage: storage,
            session: makeMockSession(),
            passcodeGate: { true },
            nowProvider: { fixedNow },
            sleepProvider: { _ in }
        )

        let deviceSession = try await coordinator.requestDeviceCode(
            provider: .githubCopilot,
            termsRiskConfirmed: false
        )
        XCTAssertEqual(deviceSession.deviceCode, "copilot-device-code-01")
        XCTAssertEqual(deviceSession.userCode, "MARC-2026")
        XCTAssertEqual(deviceSession.verificationUri, "https://github.com/login/device")

        let persistedBundle = try await coordinator.pollDeviceCodeToken(
            session: deviceSession,
            instanceId: "inst-copilot-1",
            termsRiskConfirmed: false
        )
        XCTAssertEqual(pollAttempts.value, 2, "Must retry after authorization_pending and succeed on 2nd poll")
        XCTAssertEqual(sessionExchanges.value, 1, "Must immediately exchange for short-lived Copilot session token")
        XCTAssertEqual(persistedBundle.accessToken, "ghu_marco_test_tok")
        XCTAssertEqual(persistedBundle.apiBaseUrlOverride, "https://api.githubcopilot.com")
        XCTAssertEqual(capturedCopilotHeaders.value["Authorization"], "token ghu_marco_test_tok")
        XCTAssertEqual(capturedCopilotHeaders.value["Editor-Version"], "MarcoMovie/0.8.12")
        XCTAssertEqual(capturedCopilotHeaders.value["Copilot-Integration-Id"], "vscode-chat")

        let copilotInstance = AiProviderInstance(
            id: "inst-copilot-1",
            name: "GitHub Copilot",
            presetId: "github_copilot",
            protocolType: .openaiCompatible,
            authMode: .githubCopilotDeviceFlow,
            baseUrl: "https://api.githubcopilot.com",
            model: "gpt-4o"
        )

        // Cached short-lived session token must be reused without hitting /copilot_internal/v2/token again.
        let cached1 = try await coordinator.validBearerToken(for: copilotInstance)
        let cached2 = try await coordinator.validBearerToken(for: copilotInstance)
        XCTAssertEqual(cached1.token, "tid=copilot-session-v1")
        XCTAssertEqual(cached2.token, "tid=copilot-session-v1")
        XCTAssertEqual(cached1.apiBaseUrlOverride, "https://api.githubcopilot.com")
        XCTAssertEqual(sessionExchanges.value, 1, "Valid Copilot session token must be served from cache")

        // Forced refresh mints a new short-lived session token.
        let refreshed = try await coordinator.validBearerToken(for: copilotInstance, forceRefresh: true)
        XCTAssertEqual(refreshed.token, "tid=copilot-session-v2")
        XCTAssertEqual(sessionExchanges.value, 2)
    }

    func testTermsRiskConfirmationGateForExperimentalProvidersVsOfficialPartners() async throws {
        let (storage, _, tempDir) = try makeIsolatedStorage(prefix: "v20_terms")
        defer { cleanupStorage(storage, tempDir: tempDir) }

        let kimiDeviceCalls = V20LockedBox<Int>(0)
        V20MockURLProtocol.setHandler { request in
            if request.url?.absoluteString == "https://auth.kimi.com/api/oauth/device_authorization" {
                kimiDeviceCalls.withLock { $0 += 1 }
                return .json([
                    "device_code": "kimi-dev-01",
                    "user_code": "KIMI-8888",
                    "verification_uri": "https://auth.kimi.com",
                    "expires_in": 600,
                    "interval": 5,
                ])
            }
            if request.url?.absoluteString == "https://github.com/login/device/code" {
                return .json([
                    "device_code": "gh-dev-01",
                    "user_code": "GHUB-1111",
                    "verification_uri": "https://github.com/login/device",
                    "expires_in": 600,
                    "interval": 5,
                ])
            }
            return .json(["error": "not_found"], statusCode: 404)
        }

        let coordinator = AiOAuthCoordinator(
            storage: storage,
            session: makeMockSession(),
            passcodeGate: { true },
            sleepProvider: { _ in }
        )

        // Official partners do NOT require terms confirmation.
        XCTAssertFalse(AiOAuthProviderKind.openRouter.requiresTermsRiskConfirmation)
        XCTAssertFalse(AiOAuthProviderKind.githubCopilot.requiresTermsRiskConfirmation)
        let orReq = try coordinator.buildPkceRequest(provider: .openRouter, termsRiskConfirmed: false)
        XCTAssertEqual(orReq.provider, .openRouter)
        let ghDev = try await coordinator.requestDeviceCode(provider: .githubCopilot, termsRiskConfirmed: false)
        XCTAssertEqual(ghDev.provider, .githubCopilot)

        // Experimental PKCE subscription providers (Codex / Claude / Gemini) MUST reject when unconfirmed.
        for experimentalPkce in [AiOAuthProviderKind.codex, .claude, .gemini] {
            XCTAssertTrue(experimentalPkce.requiresTermsRiskConfirmation)
            XCTAssertThrowsError(
                try coordinator.buildPkceRequest(provider: experimentalPkce, termsRiskConfirmed: false),
                "\(experimentalPkce.rawValue) must reject PKCE build when termsRiskConfirmed == false"
            ) { error in
                guard case MarcoError.unsupported = error else {
                    XCTFail("Expected MarcoError.unsupported for \(experimentalPkce.rawValue), got \(error)")
                    return
                }
            }
            let confirmedReq = try coordinator.buildPkceRequest(
                provider: experimentalPkce,
                termsRiskConfirmed: true
            )
            XCTAssertEqual(confirmedReq.provider, experimentalPkce)
            XCTAssertEqual(confirmedReq.authorizationUrl.scheme, "https")
        }

        // Experimental Device Flow provider (Kimi) MUST reject when unconfirmed and succeed when confirmed.
        XCTAssertTrue(AiOAuthProviderKind.kimi.requiresTermsRiskConfirmation)
        do {
            _ = try await coordinator.requestDeviceCode(provider: .kimi, termsRiskConfirmed: false)
            XCTFail("Kimi device flow must reject when termsRiskConfirmed == false")
        } catch let error as MarcoError {
            guard case .unsupported = error else {
                XCTFail("Expected MarcoError.unsupported for Kimi, got \(error)")
                return
            }
        }
        XCTAssertEqual(kimiDeviceCalls.value, 0)

        let kimiSession = try await coordinator.requestDeviceCode(provider: .kimi, termsRiskConfirmed: true)
        XCTAssertEqual(kimiSession.deviceCode, "kimi-dev-01")
        XCTAssertEqual(kimiDeviceCalls.value, 1)
    }

    func testAiServiceRedactSecretStripsKeysBearerRefreshTokensAndCodeVerifiers() {
        let rawLog = """
        apiKey=sk-proj-99887766aabbccdd \
        Authorization: Bearer jwtHeader.jwtPayload.jwtSig987 \
        {"access_token":"acc_secret_alpha1","refresh_token":"ref_secret_beta2","code_verifier":"verif_secret_gamma3"} \
        grant_type=refresh_token&refresh_token=rt_form_delta4&code_verifier=cv_form_eps5 \
        x-api-key: anth_key_zeta6 x-goog-api-key=gem_key_eta7 ghu_ShortTok12345
        """
        let redacted = AiService.redactSecret(rawLog)

        XCTAssertFalse(redacted.contains("sk-proj-99887766aabbccdd"))
        XCTAssertFalse(redacted.contains("jwtHeader.jwtPayload.jwtSig987"))
        XCTAssertFalse(redacted.contains("acc_secret_alpha1"))
        XCTAssertFalse(redacted.contains("ref_secret_beta2"))
        XCTAssertFalse(redacted.contains("verif_secret_gamma3"))
        XCTAssertFalse(redacted.contains("rt_form_delta4"))
        XCTAssertFalse(redacted.contains("cv_form_eps5"))
        XCTAssertFalse(redacted.contains("anth_key_zeta6"))
        XCTAssertFalse(redacted.contains("gem_key_eta7"))
        XCTAssertFalse(redacted.contains("ghu_ShortTok12345"))
        XCTAssertTrue(redacted.contains("[REDACTED]"))
        XCTAssertTrue(redacted.contains("Bearer [REDACTED]"))
    }

    // MARK: - 4. Anime Poster & ClearLogo Artwork

    func testAnimeContextResolverStrictMotionComicVsAnimeSeparation() {
        // Dynamic comic MUST stay mc1 and NEVER enter anime an1 pipeline.
        let motionComic = AnimeContextResolver.resolve(
            title: "斗破苍穹 动态漫画",
            tag: "动漫",
            area: "中国大陆"
        )
        XCTAssertTrue(motionComic.isMotionComic)
        XCTAssertFalse(motionComic.isAnime)
        XCTAssertFalse(motionComic.isJapaneseAnime)
        XCTAssertEqual(motionComic.cacheIsolationSuffix, "mc1")

        // Japanese anime -> an1 + isJapaneseAnime == true
        let jpAnime = AnimeContextResolver.resolve(
            title: "葬送的芙莉莲",
            tag: "番剧",
            area: "日本"
        )
        XCTAssertFalse(jpAnime.isMotionComic)
        XCTAssertTrue(jpAnime.isAnime)
        XCTAssertTrue(jpAnime.isJapaneseAnime)
        XCTAssertEqual(jpAnime.cacheIsolationSuffix, "mc0|an1")

        // Chinese donghua -> an1 + isJapaneseAnime == false
        let cnDonghua = AnimeContextResolver.resolve(
            title: "凡人修仙传",
            tag: "国漫/动画",
            area: "中国大陆"
        )
        XCTAssertFalse(cnDonghua.isMotionComic)
        XCTAssertTrue(cnDonghua.isAnime)
        XCTAssertFalse(cnDonghua.isJapaneseAnime)
        XCTAssertEqual(cnDonghua.cacheIsolationSuffix, "mc0|an1")

        // Live-action adaptation -> mc0
        let liveAction = AnimeContextResolver.resolve(
            title: "漫改真人剧",
            tag: "剧情/真人版",
            area: "日本"
        )
        XCTAssertFalse(liveAction.isMotionComic)
        XCTAssertFalse(liveAction.isAnime)
        XCTAssertFalse(liveAction.isJapaneseAnime)
        XCTAssertEqual(liveAction.cacheIsolationSuffix, "mc0")

        // TMDB genre ID 16 triggers isAnime == true when not a motion comic.
        let tmdbAnime = AnimeContextResolver.resolve(
            AnimeContextInput(
                title: "千与千寻",
                area: "日本",
                tmdbOriginalLanguage: "ja",
                tmdbGenreIds: [16, 14]
            )
        )
        XCTAssertFalse(tmdbAnime.isMotionComic)
        XCTAssertTrue(tmdbAnime.isAnime)
        XCTAssertTrue(tmdbAnime.isJapaneseAnime)
        XCTAssertEqual(tmdbAnime.cacheIsolationSuffix, "mc0|an1")

        // Motion comic with TMDB genre 16 STILL remains strictly mc1 (isAnime == false).
        let motionComicWithGenre16 = AnimeContextResolver.resolve(
            AnimeContextInput(
                title: "武动乾坤 动态漫画",
                tag: "动画",
                tmdbGenreIds: [16]
            )
        )
        XCTAssertTrue(motionComicWithGenre16.isMotionComic)
        XCTAssertFalse(motionComicWithGenre16.isAnime)
        XCTAssertEqual(motionComicWithGenre16.cacheIsolationSuffix, "mc1")
    }

    func testAnimePosterSelectionWindowPriorityOrderBoundedWaitAndTopPriorityImmediateReturn() async {
        // Authoritative descending rank: bilibiliSeason > tmdb > bangumi > douban > iqiyi > tencent
        XCTAssertGreaterThan(AnimePosterChannel.bilibiliSeason.priorityRank, AnimePosterChannel.tmdb.priorityRank)
        XCTAssertGreaterThan(AnimePosterChannel.tmdb.priorityRank, AnimePosterChannel.bangumi.priorityRank)
        XCTAssertGreaterThan(AnimePosterChannel.bangumi.priorityRank, AnimePosterChannel.douban.priorityRank)
        XCTAssertGreaterThan(AnimePosterChannel.douban.priorityRank, AnimePosterChannel.iqiyi.priorityRank)
        XCTAssertGreaterThan(AnimePosterChannel.iqiyi.priorityRank, AnimePosterChannel.tencent.priorityRank)
        XCTAssertEqual(AnimePosterSelectionWindow.defaultWindowSeconds, 1.2, accuracy: 0.001)

        // Scenario A: Fast low-priority tencent (20ms) loses to higher-priority tmdb (120ms) within 0.35s window.
        let windowA = AnimePosterSelectionWindow(windowSeconds: 0.35)
        let winnerA = await windowA.selectBest(channels: [
            (.tencent, { @Sendable in
                try? await Task.sleep(nanoseconds: 20_000_000)
                return "https://tencent.marco.test/poster.jpg"
            }),
            (.tmdb, { @Sendable in
                try? await Task.sleep(nanoseconds: 120_000_000)
                return "https://tmdb.marco.test/poster.jpg"
            }),
            (.bilibiliSeason, { @Sendable in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                return "https://bili.marco.test/too_slow.jpg"
            }),
        ])
        XCTAssertEqual(winnerA?.channel, .tmdb)
        XCTAssertEqual(winnerA?.value, "https://tmdb.marco.test/poster.jpg")

        // Scenario B: Top-priority bilibiliSeason finishes in 40ms -> returns immediately without waiting full 1.2s window.
        let start = Date()
        let windowB = AnimePosterSelectionWindow(windowSeconds: 1.2)
        let winnerB = await windowB.selectBest(channels: [
            (.bilibiliSeason, { @Sendable in
                try? await Task.sleep(nanoseconds: 40_000_000)
                return "https://bili.marco.test/season_official.jpg"
            }),
            (.tmdb, { @Sendable in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                return "https://tmdb.marco.test/slow.jpg"
            }),
            (.tencent, { @Sendable in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                return "https://tencent.marco.test/slow.jpg"
            }),
        ])
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertEqual(winnerB?.channel, .bilibiliSeason)
        XCTAssertEqual(winnerB?.value, "https://bili.marco.test/season_official.jpg")
        XCTAssertLessThan(
            elapsed,
            0.9,
            "Top-priority bilibiliSeason must short-circuit immediately instead of waiting full 1.2s window"
        )
    }

    func testTencentAnimePosterBadgeVerifierWidthGateAndPromoTextDetection() {
        XCTAssertTrue(TencentAnimePosterBadgeVerifier.meetsAnimeVerticalWidthGate(pixelWidth: 1200, pixelHeight: 1800))
        XCTAssertFalse(
            TencentAnimePosterBadgeVerifier.meetsAnimeVerticalWidthGate(pixelWidth: 1080, pixelHeight: 1620),
            "Vertical poster narrower than 1200px must be rejected"
        )
        XCTAssertFalse(
            TencentAnimePosterBadgeVerifier.meetsAnimeVerticalWidthGate(pixelWidth: 1600, pixelHeight: 900),
            "Landscape poster must be rejected by vertical width gate"
        )
        XCTAssertFalse(
            TencentAnimePosterBadgeVerifier.meetsAnimeVerticalWidthGate(pixelWidth: 1200, pixelHeight: 1200),
            "Square poster must be rejected by vertical width gate"
        )

        XCTAssertTrue(TencentAnimePosterBadgeVerifier.containsPromoBadgeText(["腾讯视频"]))
        XCTAssertTrue(TencentAnimePosterBadgeVerifier.containsPromoBadgeText(["全网独播"]))
        XCTAssertTrue(TencentAnimePosterBadgeVerifier.containsPromoBadgeText(["VIP会员"]))
        XCTAssertTrue(TencentAnimePosterBadgeVerifier.containsPromoBadgeText(["更新至第12集"]))
        XCTAssertTrue(TencentAnimePosterBadgeVerifier.containsPromoBadgeText(["极光TV"]))
        XCTAssertTrue(TencentAnimePosterBadgeVerifier.containsPromoBadgeText(["騰訊視頻 · 獨播"]))

        XCTAssertFalse(TencentAnimePosterBadgeVerifier.containsPromoBadgeText(["葬送的芙莉莲"]))
        XCTAssertFalse(TencentAnimePosterBadgeVerifier.containsPromoBadgeText(["Viper Chronicles"]))
    }

    func testTmdbAnimePosterAndClearLogoLanguagePriorityAndExpectsChineseScript() {
        // TMDB anime portrait poster language priority: zh > ja > null > en
        let enPoster: [String: Any] = ["file_path": "/en_poster.jpg", "iso_639_1": "en", "width": 1000, "height": 1500, "vote_average": 9.0]
        let nullPoster: [String: Any] = ["file_path": "/null_poster.jpg", "iso_639_1": NSNull(), "width": 1000, "height": 1500, "vote_average": 8.0]
        let jaPoster: [String: Any] = ["file_path": "/ja_poster.jpg", "iso_639_1": "ja", "width": 1000, "height": 1500, "vote_average": 7.0]
        let zhPoster: [String: Any] = ["file_path": "/zh_poster.jpg", "iso_639_1": "zh", "width": 1000, "height": 1500, "vote_average": 6.0]
        let frPoster: [String: Any] = ["file_path": "/fr_poster.jpg", "iso_639_1": "fr", "width": 1000, "height": 1500, "vote_average": 9.5]

        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: ["posters": [enPoster, nullPoster, jaPoster, zhPoster]],
                preferPortrait: true,
                preferAnime: true
            ),
            "/zh_poster.jpg"
        )
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: ["posters": [enPoster, nullPoster, jaPoster]],
                preferPortrait: true,
                preferAnime: true
            ),
            "/ja_poster.jpg"
        )
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: ["posters": [enPoster, nullPoster]],
                preferPortrait: true,
                preferAnime: true
            ),
            "/null_poster.jpg"
        )
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: ["posters": [frPoster, enPoster]],
                preferPortrait: true,
                preferAnime: true
            ),
            "/en_poster.jpg"
        )

        // TMDB ClearLogo anime ranking: allows ja and ranks zh > ja > null > en even when expectsChineseScript == true
        let logos: [[String: Any]] = [
            ["file_path": "/logo_en.png", "iso_639_1": "en", "width": 800, "height": 300, "vote_average": 8.0],
            ["file_path": "/logo_null.png", "iso_639_1": NSNull(), "width": 800, "height": 300, "vote_average": 8.0],
            ["file_path": "/logo_ja.png", "iso_639_1": "ja", "width": 800, "height": 300, "vote_average": 8.0],
            ["file_path": "/logo_zh_tw.png", "iso_639_1": "zh", "iso_3166_1": "TW", "width": 800, "height": 300, "vote_average": 8.0],
            ["file_path": "/logo_zh_cn.png", "iso_639_1": "zh", "iso_3166_1": "CN", "width": 800, "height": 300, "vote_average": 8.0],
        ]
        let animeRanked = StylizedTitleLogoService.rankTmdbLogoFilePaths(
            from: logos,
            expectsChineseScript: true,
            originalLanguage: "ja",
            isAnime: true
        )
        XCTAssertEqual(
            animeRanked,
            ["/logo_zh_cn.png", "/logo_zh_tw.png", "/logo_ja.png", "/logo_null.png", "/logo_en.png"]
        )

        // Contrast: non-anime expectsChineseScript still filters out ja/en
        let nonAnimeRanked = StylizedTitleLogoService.rankTmdbLogoFilePaths(
            from: logos,
            expectsChineseScript: true,
            originalLanguage: "zh",
            isAnime: false
        )
        XCTAssertEqual(nonAnimeRanked, ["/logo_zh_cn.png", "/logo_zh_tw.png", "/logo_null.png"])

        // expectsChineseScript must NOT force Chinese-only on Japanese anime with generic fantasy/costume tags.
        XCTAssertFalse(
            StylizedTitleLogoService.expectsChineseScript(
                title: "葬送的芙莉莲",
                area: "日本",
                tag: "玄幻/动漫"
            )
        )
        XCTAssertFalse(
            StylizedTitleLogoService.expectsChineseScript(
                title: "鬼灭之刃",
                area: "日本",
                tag: "古装/历史/番剧",
                tmdbOriginalLanguage: "ja",
                tmdbOriginCountries: ["JP"]
            )
        )
        XCTAssertTrue(
            StylizedTitleLogoService.expectsChineseScript(
                title: "凡人修仙传",
                area: "中国大陆",
                tag: "国漫/玄幻"
            )
        )
    }

    func testLogoTitleContentVerifierJapaneseKanaAndShinjitaiMatching() {
        // Japanese Kana original_name match (full-width & half-width Katakana)
        let frierenFull = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "葬送のフリーレン",
            targetTitle: "葬送的芙莉莲",
            originalTitle: "葬送のフリーレン"
        )
        XCTAssertTrue(frierenFull.accepted)

        let frierenHalfwidth = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "葬送のﾌﾘｰﾚﾝ",
            targetTitle: "葬送的芙莉莲",
            originalTitle: "葬送のフリーレン"
        )
        XCTAssertTrue(frierenHalfwidth.accepted)

        // Japanese Shinjitai Kanji matches both Japanese original_name and Chinese target title directly
        let jujutsuOrig = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "呪術廻戦",
            targetTitle: "咒术回战",
            originalTitle: "呪術廻戦"
        )
        XCTAssertTrue(jujutsuOrig.accepted)

        let jujutsuZhDirect = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "呪術廻戦",
            targetTitle: "咒术回战"
        )
        XCTAssertTrue(jujutsuZhDirect.accepted)

        // Shinjitai + の/之 equivalence
        let kimetsuOrig = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "鬼滅の刃",
            targetTitle: "鬼灭之刃",
            originalTitle: "鬼滅の刃"
        )
        XCTAssertTrue(kimetsuOrig.accepted)

        let kimetsuZhDirect = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "鬼滅の刃",
            targetTitle: "鬼灭之刃"
        )
        XCTAssertTrue(kimetsuZhDirect.accepted)

        // Unrelated title remains strictly rejected
        let unrelated = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "进击的巨人",
            targetTitle: "葬送的芙莉莲",
            originalTitle: "葬送のフリーレン"
        )
        XCTAssertFalse(unrelated.accepted)
    }

    func testBilibiliExplicitLogoExtractionAndAn1CacheKeyIsolation() {
        let seasonPayload: [String: Any] = [
            "title": "葬送的芙莉莲",
            "title_logo": "https://i0.hdslb.com/bfs/bangumi/frieren_title_logo.png@320w_120h.webp",
            "word_logo": "https://i1.hdslb.com/bfs/bangumi/frieren_word_logo.png",
            "cover": "https://i0.hdslb.com/bfs/bangumi/frieren_cover.png",
            "square_cover": "https://i0.hdslb.com/bfs/bangumi/frieren_square.png",
            "badge_info": ["img": "https://i0.hdslb.com/bfs/bangumi/vip_badge.png"],
            "seasons": [
                [
                    "season_id": 45001,
                    "title_logo": "//i2.hdslb.com/bfs/bangumi/frieren_s1_logo.png",
                    "cover": "https://i2.hdslb.com/bfs/bangumi/s1_cover.png",
                ],
                [
                    "season_id": 45002,
                    "display_info": [
                        "word_logo": "https://i0.hdslb.com/bfs/bangumi/frieren_s2_word_logo.png",
                    ],
                ],
            ],
        ]

        let extracted = StylizedTitleLogoService.extractBilibiliExplicitLogoUrls(from: seasonPayload)
        XCTAssertEqual(
            extracted,
            [
                "https://i0.hdslb.com/bfs/bangumi/frieren_title_logo.png",
                "https://i1.hdslb.com/bfs/bangumi/frieren_word_logo.png",
                "https://i2.hdslb.com/bfs/bangumi/frieren_s1_logo.png",
                "https://i0.hdslb.com/bfs/bangumi/frieren_s2_word_logo.png",
            ]
        )
        XCTAssertFalse(extracted.contains { $0.contains("cover") || $0.contains("square") || $0.contains("badge") })

        // Cache key isolation: mc0 (live-action) vs mc0|an1 (anime) vs mc1 (motion comic)
        let liveKey = StylizedTitleLogoService.normalizedTitleCacheKey(
            title: "凡人修仙传",
            year: "2025",
            wantMotionComic: false,
            isAnime: false
        )
        let animeKey = StylizedTitleLogoService.normalizedTitleCacheKey(
            title: "凡人修仙传",
            year: "2025",
            wantMotionComic: false,
            isAnime: true
        )
        let motionComicKey = StylizedTitleLogoService.normalizedTitleCacheKey(
            title: "凡人修仙传",
            year: "2025",
            wantMotionComic: true,
            isAnime: true
        )

        XCTAssertEqual(liveKey, "title|凡人修仙传|2025|mc0")
        XCTAssertEqual(animeKey, "title|凡人修仙传|2025|mc0|an1")
        XCTAssertEqual(motionComicKey, "title|凡人修仙传|2025|mc1")
        XCTAssertNotEqual(liveKey, animeKey)
        XCTAssertNotEqual(animeKey, motionComicKey)
        XCTAssertNotEqual(liveKey, motionComicKey)

        // End-to-end CmsVideo classification produces strictly distinct suffixes for same franchise title
        let liveVideo = CmsVideo(id: "v-live", title: "凡人修仙传", year: "2025", area: "中国大陆", tag: "古装/真人剧")
        let animeVideo = CmsVideo(id: "v-anime", title: "凡人修仙传", year: "2025", area: "中国大陆", tag: "国漫/动画")
        let mcVideo = CmsVideo(id: "v-mc", title: "凡人修仙传 动态漫画", year: "2025", area: "中国大陆", tag: "动漫")

        XCTAssertEqual(AnimeContextResolver.resolve(video: liveVideo).cacheIsolationSuffix, "mc0")
        XCTAssertEqual(AnimeContextResolver.resolve(video: animeVideo).cacheIsolationSuffix, "mc0|an1")
        XCTAssertEqual(AnimeContextResolver.resolve(video: mcVideo).cacheIsolationSuffix, "mc1")
    }
}
