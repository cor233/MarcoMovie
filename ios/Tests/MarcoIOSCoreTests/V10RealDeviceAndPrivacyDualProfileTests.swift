// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS Core — V10 Real-Device Portrait/ClearLogo/JAR/6V/Probe & Full Dual-Profile Privacy Space Tests

import Foundation
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(CoreText)
import CoreText
#endif
#if canImport(Vision)
import Vision
#endif
@testable import MarcoIOSCore

// MARK: - Isolated Offline Mocks & Binary Helpers for V10 Tests

private final class V10LockedBox<T>: @unchecked Sendable {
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

    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private struct V10MockHttpReply: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let delaySeconds: TimeInterval

    static func json(
        _ object: Any,
        statusCode: Int = 200,
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V10MockHttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
        var merged = headers
        merged["Content-Type"] = merged["Content-Type"] ?? "application/json; charset=utf-8"
        return V10MockHttpReply(
            statusCode: statusCode,
            headers: merged,
            body: data,
            delaySeconds: delaySeconds
        )
    }

    static func text(
        _ value: String,
        statusCode: Int = 200,
        contentType: String = "text/html; charset=utf-8",
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V10MockHttpReply {
        var merged = headers
        merged["Content-Type"] = merged["Content-Type"] ?? contentType
        return V10MockHttpReply(
            statusCode: statusCode,
            headers: merged,
            body: Data(value.utf8),
            delaySeconds: delaySeconds
        )
    }

    static func data(
        _ body: Data,
        statusCode: Int = 200,
        contentType: String = "image/png",
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V10MockHttpReply {
        var merged = headers
        merged["Content-Type"] = merged["Content-Type"] ?? contentType
        return V10MockHttpReply(
            statusCode: statusCode,
            headers: merged,
            body: body,
            delaySeconds: delaySeconds
        )
    }
}

private final class V10MockURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: (@Sendable (URLRequest) -> V10MockHttpReply)?
    private static var capturedRequests: [URLRequest] = []

    static func setHandler(_ newHandler: (@Sendable (URLRequest) -> V10MockHttpReply)?) {
        lock.lock()
        handler = newHandler
        capturedRequests.removeAll()
        lock.unlock()
    }

    static func allRequests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return capturedRequests
    }

    private let cancelledBox = V10LockedBox<Bool>(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.capturedRequests.append(request)
        let activeHandler = Self.handler
        Self.lock.unlock()

        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let reply = activeHandler?(request) ?? V10MockHttpReply.text("Not Found", statusCode: 404)
        let deliver = { [weak self] in
            guard let self = self, !self.cancelledBox.value else { return }
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: reply.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: reply.headers
            ) else {
                self.client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
                return
            }
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !reply.body.isEmpty {
                self.client?.urlProtocol(self, didLoad: reply.body)
            }
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if reply.delaySeconds > 0 {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(
                deadline: .now() + reply.delaySeconds,
                execute: deliver
            )
        } else {
            deliver()
        }
    }

    override func stopLoading() {
        cancelledBox.value = true
    }
}

private enum V10SyntheticBinaryHelper {
    private static func appendU16LE(_ v: UInt16, to out: inout [UInt8]) {
        out.append(UInt8(v & 0xFF))
        out.append(UInt8((v >> 8) & 0xFF))
    }

    private static func appendU32LE(_ v: UInt32, to out: inout [UInt8]) {
        out.append(UInt8(v & 0xFF))
        out.append(UInt8((v >> 8) & 0xFF))
        out.append(UInt8((v >> 16) & 0xFF))
        out.append(UInt8((v >> 24) & 0xFF))
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for b in data {
            crc ^= UInt32(b)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xEDB8_8320
                } else {
                    crc >>= 1
                }
            }
        }
        return ~crc
    }

    /// Builds a minimal stored (method 0) ZIP archive compatible with `JarDexAnalyzer`.
    static func buildStoredZip(entries: [(name: String, data: Data)]) -> Data {
        struct Record {
            let nameBytes: [UInt8]
            let crc: UInt32
            let size: UInt32
            let localOff: UInt32
        }
        var out: [UInt8] = []
        var records: [Record] = []
        records.reserveCapacity(entries.count)

        for entry in entries {
            let localOff = UInt32(out.count)
            let nameBytes = Array(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)

            appendU32LE(0x0403_4B50, to: &out)
            appendU16LE(20, to: &out)
            appendU16LE(0, to: &out)
            appendU16LE(0, to: &out)
            appendU16LE(0, to: &out)
            appendU16LE(0, to: &out)
            appendU32LE(crc, to: &out)
            appendU32LE(size, to: &out)
            appendU32LE(size, to: &out)
            appendU16LE(UInt16(nameBytes.count), to: &out)
            appendU16LE(0, to: &out)
            out.append(contentsOf: nameBytes)
            out.append(contentsOf: entry.data)

            records.append(Record(nameBytes: nameBytes, crc: crc, size: size, localOff: localOff))
        }

        let cdOffset = UInt32(out.count)
        for rec in records {
            appendU32LE(0x0201_4B50, to: &out)
            appendU16LE(20, to: &out)
            appendU16LE(20, to: &out)
            appendU16LE(0, to: &out)
            appendU16LE(0, to: &out)
            appendU16LE(0, to: &out)
            appendU16LE(0, to: &out)
            appendU32LE(rec.crc, to: &out)
            appendU32LE(rec.size, to: &out)
            appendU32LE(rec.size, to: &out)
            appendU16LE(UInt16(rec.nameBytes.count), to: &out)
            appendU16LE(0, to: &out)
            appendU16LE(0, to: &out)
            appendU16LE(0, to: &out)
            appendU16LE(0, to: &out)
            appendU32LE(0, to: &out)
            appendU32LE(rec.localOff, to: &out)
            out.append(contentsOf: rec.nameBytes)
        }
        let cdSize = UInt32(out.count) - cdOffset

        appendU32LE(0x0605_4B50, to: &out)
        appendU16LE(0, to: &out)
        appendU16LE(0, to: &out)
        appendU16LE(UInt16(records.count), to: &out)
        appendU16LE(UInt16(records.count), to: &out)
        appendU32LE(cdSize, to: &out)
        appendU32LE(cdOffset, to: &out)
        appendU16LE(0, to: &out)

        return Data(out)
    }

    /// Exact inverse of `JarDexAnalyzer.unwrapWexGuard`: ROL 1 -> XOR 0x5F -> swap 2↔9, 4↔8.
    static func wrapWexGuard(_ plain: Data) -> Data {
        var out = [UInt8](repeating: 0, count: plain.count)
        for (idx, p) in plain.enumerated() {
            let rol1 = ((p << 1) & 0xFF) | (p >> 7)
            let xored = rol1 ^ 0x5F
            let swapped: UInt8
            switch xored {
            case 2: swapped = 9
            case 9: swapped = 2
            case 4: swapped = 8
            case 8: swapped = 4
            default: swapped = xored
            }
            out[idx] = swapped
        }
        return Data(out)
    }

    static func rc4Crypt(_ input: Data, key: Data) -> Data {
        guard !input.isEmpty, !key.isEmpty else { return Data() }
        var state = [UInt8](0...255)
        let keyBytes = [UInt8](key)
        var j = 0
        for i in 0..<256 {
            j = (j + Int(state[i]) + Int(keyBytes[i % keyBytes.count])) & 0xFF
            state.swapAt(i, j)
        }
        let bytes = [UInt8](input)
        var out = [UInt8](repeating: 0, count: bytes.count)
        var i = 0
        j = 0
        for p in 0..<bytes.count {
            i = (i + 1) & 0xFF
            j = (j + Int(state[i])) & 0xFF
            state.swapAt(i, j)
            let k = state[(Int(state[i]) + Int(state[j])) & 0xFF]
            out[p] = bytes[p] ^ k
        }
        return Data(out)
    }

    /// Encodes plaintext JSON into FTY's `fty_0_0_` format: UTF-16 `+2` shift -> UTF-8 -> RC4 -> Base64.
    static func encodeFtyShiftedExt(_ plaintext: String, key: Data) -> String {
        let shiftedUnits = plaintext.utf16.map { ($0 &+ 2) & 0xFFFF }
        let shiftedStr = String(utf16CodeUnits: shiftedUnits, count: shiftedUnits.count)
        let encrypted = rc4Crypt(Data(shiftedStr.utf8), key: key)
        return "fty_0_0_\(encrypted.base64EncodedString())"
    }

    /// Builds a minimal 128-byte synthetic DEX buffer starting with valid `dex\n035\0` magic.
    static func makeMinimalDexBuffer(tagByte: UInt8) -> Data {
        var bytes = [UInt8](repeating: 0, count: 128)
        let magic: [UInt8] = [0x64, 0x65, 0x78, 0x0A, 0x30, 0x33, 0x35, 0x00]
        for (i, b) in magic.enumerated() {
            bytes[i] = b
        }
        bytes[32] = 128 // file_size = 128
        bytes[36] = 0x70 // header_size = 0x70 (112)
        bytes[40] = 0x78 // endian_tag = 0x12345678
        bytes[41] = 0x56
        bytes[42] = 0x34
        bytes[43] = 0x12
        bytes[120] = tagByte
        return Data(bytes)
    }
}

// MARK: - V10 Real-Device & Dual-Profile Privacy Space Test Suite

final class V10RealDeviceAndPrivacyDualProfileTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoIOSV10Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.supportsReadOnlyFallback = true
        JarDexAnalyzer.clearCacheForTesting()
    }

    override func tearDownWithError() throws {
        V10MockURLProtocol.setHandler(nil)
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.supportsReadOnlyFallback = true
        JarDexAnalyzer.clearCacheForTesting()
        if let dir = tempRoot {
            try? FileManager.default.removeItem(at: dir)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V10MockURLProtocol.self]
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        return URLSession(configuration: cfg)
    }

    private func makeIsolatedStorage(
        name: String,
        keychain: InMemoryKeychainStore = InMemoryKeychainStore(),
        suiteName: String? = nil
    ) -> (storage: IOSStorageManager, directory: URL, keychain: InMemoryKeychainStore, defaults: UserDefaults) {
        let dir = tempRoot.appendingPathComponent(name, isDirectory: true)
        let resolvedSuite = suiteName ?? "com.pilipala.marcoMovie.v10.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: resolvedSuite) ?? .standard
        let storage = IOSStorageManager(
            storageDirectory: dir,
            keychain: keychain,
            defaults: defaults
        )
        return (storage, dir, keychain, defaults)
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    private func makeSyntheticTransparentLogoPng(
        width: Int = 400,
        height: Int = 120,
        opaqueRects: [(x: Int, y: Int, w: Int, h: Int)] = [(50, 20, 300, 80)]
    ) throws -> Data {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for rect in opaqueRects {
            for y in max(0, rect.y)..<min(height, rect.y + rect.h) {
                for x in max(0, rect.x)..<min(width, rect.x + rect.w) {
                    let off = (y * width + x) * 4
                    pixels[off] = 248
                    pixels[off + 1] = 248
                    pixels[off + 2] = 250
                    pixels[off + 3] = 255
                }
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let cgImage: CGImage = try pixels.withUnsafeMutableBytes { rawBuf in
            let ctx = try XCTUnwrap(
                CGContext(
                    data: rawBuf.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                )
            )
            return try XCTUnwrap(ctx.makeImage())
        }
        let out = NSMutableData()
        let dest = try XCTUnwrap(
            CGImageDestinationCreateWithData(out as CFMutableData, "public.png" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    #if canImport(CoreText)
    private func makeCoreTextWordmarkPng(
        text: String,
        fontName: String = "PingFangSC-Semibold",
        fontSize: CGFloat = 92.0,
        kern: CGFloat = 10.0,
        width: Int = 560,
        height: Int = 180
    ) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let fgColor = try XCTUnwrap(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 1.0]))
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): fgColor,
            NSAttributedString.Key(rawValue: kCTKernAttributeName as String): NSNumber(value: Double(kern)),
        ]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: attrs) as CFAttributedString
        )
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(
            x: (CGFloat(width) - lineWidth) * 0.5,
            y: (CGFloat(height) - (ascent + descent)) * 0.5 + descent
        )
        CTLineDraw(line, ctx)
        let cg = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(
            CGImageDestinationCreateWithData(out as CFMutableData, "public.png" as CFString, 1, nil)
        )
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }
    #endif

    private func sampleRgbaPixel(
        from cgImage: CGImage,
        x: Int,
        y: Int
    ) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let w = cgImage.width
        let h = cgImage.height
        let bytesPerRow = w * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * h)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        try pixels.withUnsafeMutableBytes { rawBuf in
            let ctx = try XCTUnwrap(
                CGContext(
                    data: rawBuf.baseAddress,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                )
            )
            ctx.setBlendMode(.copy)
            ctx.interpolationQuality = .none
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let off = (y * w + x) * 4
        return (pixels[off], pixels[off + 1], pixels[off + 2], pixels[off + 3])
    }
    #endif

    // MARK: - Module 1: Portrait Upright Verifier & Pure Textless TMDB Portrait Gate

    func testV10Module1_PortraitUprightVerifierAndPureTextlessTmdbGate() throws {
        // 1A. normalizeRollDegrees canonical half-open interval (-180, 180]
        XCTAssertEqual(PortraitUprightVerifier.normalizeRollDegrees(0), 0, accuracy: 0.0001)
        XCTAssertEqual(PortraitUprightVerifier.normalizeRollDegrees(90), 90, accuracy: 0.0001)
        XCTAssertEqual(PortraitUprightVerifier.normalizeRollDegrees(-90), -90, accuracy: 0.0001)
        XCTAssertEqual(PortraitUprightVerifier.normalizeRollDegrees(270), -90, accuracy: 0.0001)
        XCTAssertEqual(PortraitUprightVerifier.normalizeRollDegrees(-270), 90, accuracy: 0.0001)
        XCTAssertEqual(PortraitUprightVerifier.normalizeRollDegrees(180), 180, accuracy: 0.0001)
        XCTAssertEqual(PortraitUprightVerifier.normalizeRollDegrees(-180), 180, accuracy: 0.0001)

        // 1B. evaluateFaceObservations
        for uprightRoll in [0.0, 18.0, -40.0] {
            let res = PortraitUprightVerifier.evaluateFaceObservations([(areaRatio: 0.14, rollDegrees: uprightRoll)])
            XCTAssertEqual(res.decision, .upright, "Roll \(uprightRoll)° must be classified as .upright")
            XCTAssertFalse(res.isSideways)
        }

        // Tiny background face (< 0.025) ignored
        let tinyRes = PortraitUprightVerifier.evaluateFaceObservations([(areaRatio: 0.01, rollDegrees: 90.0)])
        XCTAssertEqual(tinyRes.decision, .upright, "Tiny background face (area 0.01 < 0.025) must be ignored")
        XCTAssertEqual(tinyRes.detectedFaceCount, 1)
        XCTAssertEqual(tinyRes.primaryFaceAreaRatio, 0.0, accuracy: 0.0001)

        // Significant sideways CCW face (+90° -> rotate 90° CW)
        let ccwRes = PortraitUprightVerifier.evaluateFaceObservations([(areaRatio: 0.12, rollDegrees: 90.0)])
        XCTAssertTrue(ccwRes.isSideways)
        XCTAssertEqual(
            ccwRes.decision,
            .sideways(degreesToRotateClockwise: 90, detectedRollDegrees: 90.0, faceAreaRatio: 0.12)
        )

        // Significant sideways CW face (-85° -> rotate 270° CW / 90° CCW)
        let cwRes = PortraitUprightVerifier.evaluateFaceObservations([(areaRatio: 0.08, rollDegrees: -85.0)])
        XCTAssertTrue(cwRes.isSideways)
        XCTAssertEqual(
            cwRes.decision,
            .sideways(degreesToRotateClockwise: 270, detectedRollDegrees: -85.0, faceAreaRatio: 0.08)
        )

        // Exact inclusive boundary checks: [65°, 115°] sideways; 64.5° & 115.5° upright
        let b65 = PortraitUprightVerifier.evaluateFaceObservations([(areaRatio: 0.10, rollDegrees: 65.0)])
        XCTAssertEqual(b65.decision, .sideways(degreesToRotateClockwise: 90, detectedRollDegrees: 65.0, faceAreaRatio: 0.10))
        let b115 = PortraitUprightVerifier.evaluateFaceObservations([(areaRatio: 0.10, rollDegrees: 115.0)])
        XCTAssertEqual(b115.decision, .sideways(degreesToRotateClockwise: 90, detectedRollDegrees: 115.0, faceAreaRatio: 0.10))
        let bNeg65 = PortraitUprightVerifier.evaluateFaceObservations([(areaRatio: 0.10, rollDegrees: -65.0)])
        XCTAssertEqual(bNeg65.decision, .sideways(degreesToRotateClockwise: 270, detectedRollDegrees: -65.0, faceAreaRatio: 0.10))
        let bNeg115 = PortraitUprightVerifier.evaluateFaceObservations([(areaRatio: 0.10, rollDegrees: -115.0)])
        XCTAssertEqual(bNeg115.decision, .sideways(degreesToRotateClockwise: 270, detectedRollDegrees: -115.0, faceAreaRatio: 0.10))
        XCTAssertEqual(PortraitUprightVerifier.evaluateFaceObservations([(areaRatio: 0.10, rollDegrees: 64.5)]).decision, .upright)
        XCTAssertEqual(PortraitUprightVerifier.evaluateFaceObservations([(areaRatio: 0.10, rollDegrees: 115.5)]).decision, .upright)

        // Multi-face selection: largest significant face (areaRatio 0.18) beats smaller faces (0.04)
        let multiRes = PortraitUprightVerifier.evaluateFaceObservations([
            (areaRatio: 0.04, rollDegrees: 0.0),
            (areaRatio: 0.18, rollDegrees: 88.0),
            (areaRatio: 0.05, rollDegrees: -90.0),
        ])
        XCTAssertEqual(multiRes.detectedFaceCount, 3)
        XCTAssertEqual(multiRes.primaryFaceAreaRatio, 0.18, accuracy: 0.0001)
        XCTAssertEqual(
            multiRes.decision,
            .sideways(degreesToRotateClockwise: 90, detectedRollDegrees: 88.0, faceAreaRatio: 0.18)
        )

        // 1C. rotateCGImage mathematical pixel orientation proof on 80x40 4-quadrant image
        #if canImport(CoreGraphics) && canImport(ImageIO)
        let origW = 80
        let origH = 40
        var quadPixels = [UInt8](repeating: 0, count: origW * origH * 4)
        for y in 0..<origH {
            for x in 0..<origW {
                let off = (y * origW + x) * 4
                let isTop = y < (origH / 2)
                let isLeft = x < (origW / 2)
                if isTop && isLeft {
                    // Top-Left: RED
                    quadPixels[off] = 255; quadPixels[off + 1] = 0; quadPixels[off + 2] = 0; quadPixels[off + 3] = 255
                } else if isTop && !isLeft {
                    // Top-Right: GREEN
                    quadPixels[off] = 0; quadPixels[off + 1] = 255; quadPixels[off + 2] = 0; quadPixels[off + 3] = 255
                } else if !isTop && isLeft {
                    // Bottom-Left: BLUE
                    quadPixels[off] = 0; quadPixels[off + 1] = 0; quadPixels[off + 2] = 255; quadPixels[off + 3] = 255
                } else {
                    // Bottom-Right: YELLOW
                    quadPixels[off] = 255; quadPixels[off + 1] = 255; quadPixels[off + 2] = 0; quadPixels[off + 3] = 255
                }
            }
        }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let sourceImage: CGImage = try quadPixels.withUnsafeMutableBytes { rawBuf in
            let ctx = try XCTUnwrap(
                CGContext(
                    data: rawBuf.baseAddress,
                    width: origW,
                    height: origH,
                    bitsPerComponent: 8,
                    bytesPerRow: origW * 4,
                    space: srgb,
                    bitmapInfo: bitmapInfo
                )
            )
            return try XCTUnwrap(ctx.makeImage())
        }

        func assertColor(
            _ px: (r: UInt8, g: UInt8, b: UInt8, a: UInt8),
            rHigh: Bool,
            gHigh: Bool,
            bHigh: Bool,
            _ label: String
        ) {
            if rHigh { XCTAssertGreaterThanOrEqual(px.r, 240, "\(label): expected high R") } else { XCTAssertLessThanOrEqual(px.r, 15, "\(label): expected low R") }
            if gHigh { XCTAssertGreaterThanOrEqual(px.g, 240, "\(label): expected high G") } else { XCTAssertLessThanOrEqual(px.g, 15, "\(label): expected low G") }
            if bHigh { XCTAssertGreaterThanOrEqual(px.b, 240, "\(label): expected high B") } else { XCTAssertLessThanOrEqual(px.b, 15, "\(label): expected low B") }
            XCTAssertGreaterThanOrEqual(px.a, 240, "\(label): expected opaque A")
        }

        // Rotate 90° CW: 80x40 -> 40x80
        // Visual TL(Red)->TR, TR(Green)->BR, BR(Yellow)->BL, BL(Blue)->TL
        let rot90 = try XCTUnwrap(PortraitUprightVerifier.rotateCGImage(sourceImage, clockwiseDegrees: 90))
        XCTAssertEqual(rot90.width, 40)
        XCTAssertEqual(rot90.height, 80)
        assertColor(try sampleRgbaPixel(from: rot90, x: 10, y: 20), rHigh: false, gHigh: false, bHigh: true, "90CW TL=Blue")
        assertColor(try sampleRgbaPixel(from: rot90, x: 30, y: 20), rHigh: true, gHigh: false, bHigh: false, "90CW TR=Red")
        assertColor(try sampleRgbaPixel(from: rot90, x: 10, y: 60), rHigh: true, gHigh: true, bHigh: false, "90CW BL=Yellow")
        assertColor(try sampleRgbaPixel(from: rot90, x: 30, y: 60), rHigh: false, gHigh: true, bHigh: false, "90CW BR=Green")

        // Rotate 270° CW (90° CCW): 80x40 -> 40x80
        // Visual TL(Red)->BL, TR(Green)->TL, BR(Yellow)->TR, BL(Blue)->BR
        let rot270 = try XCTUnwrap(PortraitUprightVerifier.rotateCGImage(sourceImage, clockwiseDegrees: 270))
        XCTAssertEqual(rot270.width, 40)
        XCTAssertEqual(rot270.height, 80)
        assertColor(try sampleRgbaPixel(from: rot270, x: 10, y: 20), rHigh: false, gHigh: true, bHigh: false, "270CW TL=Green")
        assertColor(try sampleRgbaPixel(from: rot270, x: 30, y: 20), rHigh: true, gHigh: true, bHigh: false, "270CW TR=Yellow")
        assertColor(try sampleRgbaPixel(from: rot270, x: 10, y: 60), rHigh: true, gHigh: false, bHigh: false, "270CW BL=Red")
        assertColor(try sampleRgbaPixel(from: rot270, x: 30, y: 60), rHigh: false, gHigh: false, bHigh: true, "270CW BR=Blue")

        // Rotate 180°: 80x40 -> 80x40
        // Visual TL(Red)->BR, TR(Green)->BL, BL(Blue)->TR, BR(Yellow)->TL
        let rot180 = try XCTUnwrap(PortraitUprightVerifier.rotateCGImage(sourceImage, clockwiseDegrees: 180))
        XCTAssertEqual(rot180.width, 80)
        XCTAssertEqual(rot180.height, 40)
        assertColor(try sampleRgbaPixel(from: rot180, x: 20, y: 10), rHigh: true, gHigh: true, bHigh: false, "180 TL=Yellow")
        assertColor(try sampleRgbaPixel(from: rot180, x: 60, y: 10), rHigh: false, gHigh: false, bHigh: true, "180 TR=Blue")
        assertColor(try sampleRgbaPixel(from: rot180, x: 20, y: 30), rHigh: false, gHigh: true, bHigh: false, "180 BL=Green")
        assertColor(try sampleRgbaPixel(from: rot180, x: 60, y: 30), rHigh: true, gHigh: false, bHigh: false, "180 BR=Red")
        #endif

        // 1D. selectBestTextlessKeyArtPath pure-textless portrait gate
        let taggedZhPoster: [String: Any] = [
            "file_path": "/tagged_zh_poster.jpg",
            "iso_639_1": "zh",
            "width": 1200,
            "height": 1800,
            "vote_average": 9.8,
            "vote_count": 300,
        ]
        let taggedEnPoster: [String: Any] = [
            "file_path": "/tagged_en_poster.jpg",
            "iso_639_1": "en",
            "width": 1200,
            "height": 1800,
            "vote_average": 9.6,
            "vote_count": 250,
        ]
        let textlessLandscapePoster: [String: Any] = [
            "file_path": "/textless_wide.jpg",
            "iso_639_1": NSNull(),
            "width": 1920,
            "height": 1080,
            "vote_average": 9.9,
        ]
        let textlessNearSquarePoster: [String: Any] = [
            "file_path": "/textless_near_square.jpg",
            "iso_639_1": NSNull(),
            "width": 1000,
            "height": 1080, // 1080 < 1000 * 1.12
            "vote_average": 9.5,
        ]
        let textlessBackdrop: [String: Any] = [
            "file_path": "/textless_backdrop.jpg",
            "iso_639_1": NSNull(),
            "width": 1920,
            "height": 1080,
            "vote_average": 9.9,
        ]

        let noPureTextlessRoot: [String: Any] = [
            "posters": [taggedZhPoster, taggedEnPoster, textlessLandscapePoster, textlessNearSquarePoster],
            "backdrops": [textlessBackdrop],
        ]
        XCTAssertNil(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: noPureTextlessRoot,
                preferPortrait: true,
                requirePureTextlessPortrait: true
            ),
            "requirePureTextlessPortrait must reject language-tagged, landscape, and near-square posters"
        )

        let pureTextlessPortrait: [String: Any] = [
            "file_path": "/pure_textless_portrait.jpg",
            "iso_639_1": NSNull(),
            "width": 1000,
            "height": 1500, // 1500 >= 1000 * 1.12
            "vote_average": 7.5,
            "vote_count": 20,
        ]
        let withPureTextlessRoot: [String: Any] = [
            "posters": [taggedZhPoster, taggedEnPoster, textlessLandscapePoster, textlessNearSquarePoster, pureTextlessPortrait],
            "backdrops": [textlessBackdrop],
        ]
        XCTAssertEqual(
            TmdbNetworkCoordinator.selectBestTextlessKeyArtPath(
                fromImagesJson: withPureTextlessRoot,
                preferPortrait: true,
                requirePureTextlessPortrait: true
            ),
            "/pure_textless_portrait.jpg",
            "requirePureTextlessPortrait must select ONLY iso_639_1 == null portrait poster with height >= width * 1.12"
        )
    }

    // MARK: - Module 2: Authoritative ClearLogo, Vision OCR Verifier, Cache Schema v3 & Read-Only TMDB Parsers

    func testV10Module2_AuthoritativeClearLogoOcrVerifierAndCacheSchemaV3() async throws {
        // 2A. LogoTitleContentVerifier.evaluateTitleMatch deterministic rules
        for emptyInput in ["", "   ", "👍⭐↪"] {
            let res = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: emptyInput, targetTitle: "盗梦空间")
            XCTAssertFalse(res.accepted, "Empty/emoji OCR '\(emptyInput)' must be rejected")
            XCTAssertEqual(res.reason, "empty_ocr_no_text")
        }

        let spamCases: [(ocr: String, title: String)] = [
            ("3D JianMo", "超能陆战队"),
            ("群音殿", "这个杀手不太冷"),
            ("表情包", "盗梦空间"),
            ("公众号扫码关注", "繁花"),
            ("崩坏：星穹铁道", "盗梦空间"),
        ]
        for pair in spamCases {
            let res = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: pair.ocr, targetTitle: pair.title)
            XCTAssertFalse(res.accepted, "Watermark/spam '\(pair.ocr)' must be rejected for '\(pair.title)'")
            XCTAssertTrue(
                res.reason.hasPrefix("watermark_or_spam_rejected"),
                "Unexpected reason '\(res.reason)' for spam '\(pair.ocr)'"
            )
        }

        let mismatchJoker = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: "笑到懵", targetTitle: "小丑")
        XCTAssertFalse(mismatchJoker.accepted)
        XCTAssertEqual(mismatchJoker.reason, "title_mismatch")

        // Simplified <-> Traditional Chinese & season suffix stripping
        let tradMatch = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: "盜夢空間", targetTitle: "盗梦空间")
        XCTAssertTrue(tradMatch.accepted)
        XCTAssertEqual(tradMatch.reason, "chinese_title_matched")
        XCTAssertEqual(tradMatch.matchedRatio, 1.0, accuracy: 0.001)

        let seasonMatch = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: "庆余年", targetTitle: "庆余年 第二季")
        XCTAssertTrue(seasonMatch.accepted)
        XCTAssertEqual(seasonMatch.reason, "chinese_title_matched")

        // >= 60% Han core character hit rate boundary (3/5 = 60% passes, 2/5 = 40% rejected)
        let pass60 = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: "星际穿", targetTitle: "星际穿越者")
        XCTAssertTrue(pass60.accepted, "3/5 = 60% Chinese core hit rate must pass")
        XCTAssertEqual(pass60.matchedRatio, 0.60, accuracy: 0.001)

        let fail40 = LogoTitleContentVerifier.evaluateTitleMatch(recognizedText: "星际", targetTitle: "星际穿越者")
        XCTAssertFalse(fail40.accepted, "2/5 = 40% Chinese core hit rate must be rejected")
        XCTAssertEqual(fail40.matchedRatio, 0.40, accuracy: 0.001)

        // Bilingual & original English matching
        let origEnglish = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "INCEPTION",
            targetTitle: "盗梦空间",
            originalTitle: "Inception"
        )
        XCTAssertTrue(origEnglish.accepted)
        XCTAssertEqual(origEnglish.reason, "latin_title_matched")

        let mixedBilingual = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "STEPS",
            targetTitle: "童话继姐妹 STEPS"
        )
        XCTAssertTrue(mixedBilingual.accepted)
        XCTAssertEqual(mixedBilingual.reason, "latin_title_matched")

        // 2B. Stage A authoritative priority, Bilibili explicit whitelist, & TMDB null-lang OCR rejection
        #if canImport(CoreGraphics) && canImport(ImageIO)
        let validLogoPng = try makeSyntheticTransparentLogoPng()
        let logoService = StylizedTitleLogoService(
            cacheDirectory: tempRoot.appendingPathComponent("v10_stage_a_cache", isDirectory: true)
        )
        defer { logoService.clearAllCaches() }

        #if canImport(CoreText) && canImport(Vision)
        let changanLogoPng = try makeCoreTextWordmarkPng(
            text: "长安三万里",
            fontName: "PingFangSC-Semibold",
            fontSize: 88.0,
            kern: 6.0,
            width: 620,
            height: 180
        )
        let santiLogoPng = try makeCoreTextWordmarkPng(
            text: "三体",
            fontName: "PingFangSC-Semibold",
            fontSize: 112.0,
            kern: 36.0,
            width: 520,
            height: 180
        )

        // 2B-1: Stage A TMDB explicit zh (80ms) wins over fast Bing (5ms) with V17 100% OCR verification
        let bingQueryCount = V10LockedBox<Int>(0)
        V10MockURLProtocol.setHandler { req in
            guard let url = req.url, let host = url.host?.lowercased() else {
                return .text("Not Found", statusCode: 404)
            }
            if host == "api.themoviedb.org" {
                if url.path.contains("/3/search/multi") {
                    let movie: [String: Any] = [
                        "id": 10001,
                        "media_type": "movie",
                        "title": "长安三万里",
                        "original_title": "长安三万里",
                        "original_language": "zh",
                        "origin_country": ["CN"],
                        "release_date": "2023-07-08",
                        "popularity": 92.0,
                    ]
                    return .json(["results": [movie]], delaySeconds: 0.04)
                }
                if url.path.contains("/3/movie/10001/images") {
                    let logo: [String: Any] = [
                        "file_path": "/v10_changan_zh.png",
                        "iso_639_1": "zh",
                        "iso_3166_1": "CN",
                        "width": 620,
                        "height": 180,
                        "vote_average": 9.4,
                    ]
                    return .json(["logos": [logo]], delaySeconds: 0.04)
                }
            }
            if host == "image.tmdb.org", url.path.hasSuffix("/v10_changan_zh.png") {
                return .data(changanLogoPng, statusCode: 200)
            }
            if host == "cn.bing.com" {
                bingQueryCount.withLock { $0 += 1 }
                return .text(
                    #"<a m="{&quot;murl&quot;:&quot;https://cdn.v10.test/bing_fast.png&quot;,&quot;t&quot;:&quot;长安三万里 clearlogo&quot;}"></a>"#,
                    delaySeconds: 0.005
                )
            }
            return .text("Not Found", statusCode: 404)
        }
        let stageASession = makeMockSession()
        defer { stageASession.invalidateAndCancel() }
        let stageAResolved = await logoService.resolveLogo(
            for: CmsVideo(id: "v10_changan", title: "长安三万里", year: "2023", area: "中国大陆"),
            tmdbApiKey: "v10_tmdb_key",
            isPrivate: false,
            session: stageASession
        )
        let unwrappedStageA = try XCTUnwrap(stageAResolved, "Authoritative TMDB explicit zh logo must resolve")
        XCTAssertEqual(unwrappedStageA.tier, 2)
        XCTAssertTrue(unwrappedStageA.sourceUrl.hasSuffix("/v10_changan_zh.png"))
        _ = bingQueryCount.value // Under V16 hedged parallel race, Bing races concurrently at t=0ms while TMDB wins within the 220ms priority window

        // 2B-2: Bilibili PGC explicit title_logo accepted (with V17 100% OCR) while cover is ignored; Bangumi NEVER queried
        let bangumiHits = V10LockedBox<Int>(0)
        let coverHits = V10LockedBox<Int>(0)
        V10MockURLProtocol.setHandler { req in
            guard let url = req.url, let host = url.host?.lowercased() else {
                return .text("Not Found", statusCode: 404)
            }
            if host == "api.bgm.tv" || host == "bgm.tv" {
                bangumiHits.withLock { $0 += 1 }
                return .text("Not Found", statusCode: 404)
            }
            if host == "api.themoviedb.org" {
                let empty: [[String: Any]] = []
                return .json(["results": empty])
            }
            if host == "api.bilibili.com", url.path.contains("/x/web-interface/search/type") {
                let item: [String: Any] = [
                    "title": "<em>三体</em>",
                    "season_id": 88001,
                    "pubtime": 1673740800,
                    "cover": "https://cdn.v10.test/bili_cover_nonlogo.png",
                    "square_cover": "https://cdn.v10.test/bili_square_nonlogo.png",
                    "badge": "https://cdn.v10.test/bili_badge_nonlogo.png",
                    "title_logo": "https://cdn.v10.test/bili_explicit_title_logo.png",
                ]
                return .json(["data": ["result": [item]]])
            }
            if host == "cdn.v10.test", url.path == "/bili_cover_nonlogo.png" {
                coverHits.withLock { $0 += 1 }
                return .data(santiLogoPng, statusCode: 200)
            }
            if host == "cdn.v10.test", url.path == "/bili_explicit_title_logo.png" {
                return .data(santiLogoPng, statusCode: 200)
            }
            return .text("Not Found", statusCode: 404)
        }
        let biliSession = makeMockSession()
        defer { biliSession.invalidateAndCancel() }
        let biliResolved = await logoService.resolveLogo(
            for: CmsVideo(id: "v10_santi", title: "三体", year: "2023", area: "中国大陆"),
            tmdbApiKey: "v10_tmdb_key",
            isPrivate: false,
            session: biliSession
        )
        let unwrappedBili = try XCTUnwrap(biliResolved, "Bilibili explicit title_logo must resolve in Stage A")
        XCTAssertEqual(unwrappedBili.tier, 2)
        XCTAssertEqual(unwrappedBili.sourceUrl, "https://cdn.v10.test/bili_explicit_title_logo.png")
        XCTAssertEqual(coverHits.value, 0, "Bilibili non-logo cover field must NEVER be fetched")
        XCTAssertEqual(bangumiHits.value, 0, "Bangumi API must NEVER be queried in V10")
        #endif

        // 2B-3: TMDB iso_639_1 == null returning blank textless graphic PNG rejected by LogoTitleContentVerifier
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        V10MockURLProtocol.setHandler { req in
            guard let url = req.url, let host = url.host?.lowercased() else {
                return .text("Not Found", statusCode: 404)
            }
            if host == "api.themoviedb.org" {
                if url.path.contains("/3/search/multi") {
                    let movie: [String: Any] = [
                        "id": 10002,
                        "media_type": "movie",
                        "title": "盗梦空间",
                        "original_title": "Inception",
                        "original_language": "en",
                        "origin_country": ["US"],
                        "release_date": "2010-07-16",
                        "popularity": 95.0,
                    ]
                    return .json(["results": [movie]])
                }
                if url.path.contains("/3/movie/10002/images") {
                    let untaggedLogo: [String: Any] = [
                        "file_path": "/v10_null_blank_car.png",
                        "iso_639_1": NSNull(),
                        "width": 500,
                        "height": 150,
                        "vote_average": 9.0,
                    ]
                    return .json(["logos": [untaggedLogo]])
                }
            }
            if host == "image.tmdb.org", url.path.hasSuffix("/v10_null_blank_car.png") {
                return .data(validLogoPng, statusCode: 200)
            }
            return .text("Not Found", statusCode: 404)
        }
        let nullLangSession = makeMockSession()
        defer { nullLangSession.invalidateAndCancel() }
        let nullLangResolved = await logoService.resolveLogo(
            for: CmsVideo(id: "v10_inception_null", title: "盗梦空间", year: "2010", area: "美国"),
            tmdbApiKey: "v10_tmdb_key",
            isPrivate: false,
            session: nullLangSession
        )
        XCTAssertNil(
            nullLangResolved,
            "TMDB untagged iso_639_1 == null blank graphic must be rejected by LogoTitleContentVerifier"
        )
        #endif

        // 2C. ClearLogo cache schema v5 migration (marco.clearlogo.cache_schema_version)
        XCTAssertEqual(StylizedTitleLogoService.currentCacheSchemaVersion, 5)
        let primaryCacheDir = tempRoot.appendingPathComponent("MarcoClearLogos", isDirectory: true)
        let legacyCacheDir = tempRoot.appendingPathComponent("MarcoTitleLogos", isDirectory: true)
        try FileManager.default.createDirectory(at: primaryCacheDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacyCacheDir, withIntermediateDirectories: true)
        let stalePng = primaryCacheDir.appendingPathComponent("stale_logo.png")
        let staleMeta = primaryCacheDir.appendingPathComponent("stale_logo.meta.json")
        let legacyPng = legacyCacheDir.appendingPathComponent("legacy_logo.png")
        let legacyMeta = legacyCacheDir.appendingPathComponent("legacy_logo.meta.json")
        try Data("stale".utf8).write(to: stalePng)
        try Data("{}".utf8).write(to: staleMeta)
        try Data("legacy".utf8).write(to: legacyPng)
        try Data("{}".utf8).write(to: legacyMeta)

        let migrationSuiteName = "com.pilipala.marcoMovie.v10.schema.\(UUID().uuidString)"
        let migrationDefaults = try XCTUnwrap(UserDefaults(suiteName: migrationSuiteName))
        defer { migrationDefaults.removePersistentDomain(forName: migrationSuiteName) }
        migrationDefaults.set(4, forKey: StylizedTitleLogoService.cacheSchemaVersionKey)

        let didMigrate = StylizedTitleLogoService.migrateCacheDirectoryIfNeeded(
            directories: [primaryCacheDir, legacyCacheDir],
            userDefaults: migrationDefaults
        )
        XCTAssertTrue(didMigrate, "Migration must run when stored schema version (4) < 5")
        XCTAssertFalse(FileManager.default.fileExists(atPath: stalePng.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleMeta.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyPng.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyMeta.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: primaryCacheDir.path))
        XCTAssertEqual(
            migrationDefaults.integer(forKey: StylizedTitleLogoService.cacheSchemaVersionKey),
            StylizedTitleLogoService.currentCacheSchemaVersion
        )

        // Subsequent migration call is a no-op and preserves fresh files
        let freshPng = primaryCacheDir.appendingPathComponent("fresh_v5.png")
        try Data("fresh".utf8).write(to: freshPng)
        let didMigrateSecond = StylizedTitleLogoService.migrateCacheDirectoryIfNeeded(
            directories: [primaryCacheDir, legacyCacheDir],
            userDefaults: migrationDefaults
        )
        XCTAssertFalse(didMigrateSecond, "Second migration call must return false once at schema v5")
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshPng.path), "Fresh v5 cache file must survive")

        // 2D. Read-only TMDB web parsers & isV4BearerToken
        let searchHtml = """
        <div class="card">
          <a href="/movie/27205-inception"><h2>盗梦空间 <span class="title">(Inception)</span></h2></a>
          <span class="release_date">2010-07-16</span>
        </div>
        <div class="card">
          <a href="/tv/88888-other"><h2>盗梦空间番外 <span class="title">(Other)</span></h2></a>
          <span class="release_date">2022-01-01</span>
        </div>
        """
        let webMatch = try XCTUnwrap(
            TmdbNetworkCoordinator.parseReadOnlyTmdbSearchMatch(
                from: searchHtml,
                title: "盗梦空间",
                year: "2010"
            )
        )
        XCTAssertEqual(webMatch.mediaType, "movie")
        XCTAssertEqual(webMatch.id, 27205)
        XCTAssertEqual(webMatch.originalTitle, "Inception")

        let logosPageHtml = """
        <ul>
          <li class="card">
            <a href="/t/p/original/ro_logo_zh_cn.png"><img src="/t/p/w500/ro_logo_zh_cn.png" /></a>
            <select><option value="zh-CN" selected>简体中文</option></select>
            <span>800x240</span>
          </li>
          <li class="card">
            <a href="/t/p/original/ro_logo_null.png"><img src="/t/p/w500/ro_logo_null.png" /></a>
            <span>No Language</span>
            <span>640x180</span>
          </li>
        </ul>
        """
        let parsedLogos = TmdbNetworkCoordinator.parseReadOnlyTmdbImagesPage(html: logosPageHtml, kind: "logos")
        XCTAssertEqual(parsedLogos.count, 2)
        XCTAssertEqual(parsedLogos[0]["file_path"] as? String, "/ro_logo_zh_cn.png")
        XCTAssertEqual(parsedLogos[0]["iso_639_1"] as? String, "zh")
        XCTAssertEqual(parsedLogos[0]["iso_3166_1"] as? String, "CN")
        XCTAssertEqual(parsedLogos[0]["width"] as? Int, 800)
        XCTAssertEqual(parsedLogos[0]["height"] as? Int, 240)
        XCTAssertEqual(parsedLogos[1]["file_path"] as? String, "/ro_logo_null.png")
        XCTAssertTrue(parsedLogos[1]["iso_639_1"] is NSNull)
        XCTAssertEqual(parsedLogos[1]["width"] as? Int, 640)
        XCTAssertEqual(parsedLogos[1]["height"] as? Int, 180)

        let postersPageHtml = """
        <ul>
          <li class="card">
            <a href="/t/p/original/skip_vector.svg"></a>
            <span>No Language</span><span>1000x1500</span>
          </li>
          <li class="card">
            <a href="/t/p/original/clean_poster.jpg"></a>
            <span>No Language</span><span>1000x1500</span>
          </li>
        </ul>
        """
        let parsedPosters = TmdbNetworkCoordinator.parseReadOnlyTmdbImagesPage(html: postersPageHtml, kind: "posters")
        XCTAssertEqual(parsedPosters.count, 1)
        XCTAssertEqual(parsedPosters[0]["file_path"] as? String, "/clean_poster.jpg")

        XCTAssertFalse(TmdbNetworkCoordinator.isV4BearerToken(String(repeating: "a", count: 32)))
        XCTAssertFalse(TmdbNetworkCoordinator.isV4BearerToken("  " + String(repeating: "b", count: 63) + "  "))
        XCTAssertTrue(TmdbNetworkCoordinator.isV4BearerToken(String(repeating: "c", count: 64)))
        XCTAssertTrue(TmdbNetworkCoordinator.isV4BearerToken(String(repeating: "d", count: 160)))
    }

    // MARK: - Module 3: Single-Flight JAR Cache, FTY Ext Decrypt, WEX/DEX, 6V HTML, Non-HTTP Guard & Probe Verification

    func testV10Module3_JarSingleFlightCacheFtyExtDecryptDexCrossMergeSixVAndProbeGuard() async throws {
        // 3A. Single-flight JAR coalescing + memory/disk cache + drifted MD5 reuse
        JarDexAnalyzer.clearJarBytesCacheForTesting()
        let syntheticJarPayload = V10SyntheticBinaryHelper.buildStoredZip(entries: [
            (name: "classes.dex", data: V10SyntheticBinaryHelper.makeMinimalDexBuffer(tagByte: 0x11)),
        ])
        let networkFetchCount = V10LockedBox<Int>(0)
        let jarUrl = "https://cdn.v10.test/plugins/singleflight.jar"

        let concurrentResults = try await withThrowingTaskGroup(
            of: (data: Data, md5Matched: Bool, warning: String?).self
        ) { group in
            for _ in 0..<6 {
                group.addTask {
                    try await JarDexAnalyzer.fetchJarBytes(
                        reference: jarUrl,
                        fetcher: { _, _ in
                            networkFetchCount.withLock { $0 += 1 }
                            try await Task.sleep(nanoseconds: 60_000_000)
                            return syntheticJarPayload
                        }
                    )
                }
            }
            var collected: [(data: Data, md5Matched: Bool, warning: String?)] = []
            for try await item in group {
                collected.append(item)
            }
            return collected
        }
        XCTAssertEqual(concurrentResults.count, 6)
        XCTAssertEqual(networkFetchCount.value, 1, "6 concurrent fetchJarBytes calls must coalesce into 1 network fetch")
        for res in concurrentResults {
            XCTAssertEqual(res.data, syntheticJarPayload)
            XCTAssertTrue(res.md5Matched)
            XCTAssertNil(res.warning)
        }

        // Subsequent call with drifted `;md5;` reuses cached bytes with 0 extra network calls + warning
        let driftedResult = try await JarDexAnalyzer.fetchJarBytes(
            reference: "\(jarUrl);md5;deadbeefdeadbeefdeadbeefdeadbeef",
            fetcher: { _, _ in
                networkFetchCount.withLock { $0 += 1 }
                return syntheticJarPayload
            }
        )
        XCTAssertEqual(networkFetchCount.value, 1, "Drifted MD5 lookup must hit warm JAR cache with 0 extra network fetches")
        XCTAssertEqual(driftedResult.data, syntheticJarPayload)
        XCTAssertFalse(driftedResult.md5Matched)
        XCTAssertNotNil(driftedResult.warning)

        // 3B. unwrapWexGuard 256-byte round-trip + multi-DEX extraction from WEX guard archive
        let allBytes = Data((0...255).map { UInt8($0) })
        let wexWrappedAll = V10SyntheticBinaryHelper.wrapWexGuard(allBytes)
        XCTAssertNotEqual(wexWrappedAll, allBytes)
        XCTAssertEqual(JarDexAnalyzer.unwrapWexGuard(wexWrappedAll), allBytes)

        let dex1 = V10SyntheticBinaryHelper.makeMinimalDexBuffer(tagByte: 0xA1)
        let dex2 = V10SyntheticBinaryHelper.makeMinimalDexBuffer(tagByte: 0xB2)
        let innerWexZip = V10SyntheticBinaryHelper.buildStoredZip(entries: [
            (name: "classes.dex", data: dex1),
            (name: "classes2.dex", data: dex2),
        ])
        let outerWexJar = V10SyntheticBinaryHelper.buildStoredZip(entries: [
            (name: "assets/wexshinidie.guard", data: V10SyntheticBinaryHelper.wrapWexGuard(innerWexZip)),
        ])
        let extractedDexes = JarDexAnalyzer.extractAllDexBuffers(from: outerWexJar)
        XCTAssertEqual(extractedDexes.count, 2, "WEX guard archive must unwrap multi-DEX classes.dex + classes2.dex")

        // 3C. deriveFtyNativeXorMask (unknown mask 0x6B) & decodeGuardExtension (fty_0_0_, Base64, plain JSON)
        let ftyKeyString = "K9mPq2Rx7Tv4Z"
        let ftyKeyData = Data(ftyKeyString.utf8)
        XCTAssertEqual(ftyKeyData.count, 13)
        let xorMask: UInt8 = 0x6B
        var syntheticSoBytes = [UInt8](repeating: 0x00, count: 0x19200)
        for (i, byte) in ftyKeyData.enumerated() {
            syntheticSoBytes[0x19198 + i] = byte ^ xorMask
        }
        let syntheticSoData = Data(syntheticSoBytes)
        XCTAssertEqual(
            JarDexAnalyzer.deriveFtyNativeXorMask(from: syntheticSoData),
            xorMask,
            "deriveFtyNativeXorMask must dynamically recover unknown XOR mask 0x6B"
        )

        let ftyJarData = V10SyntheticBinaryHelper.buildStoredZip(entries: [
            (name: "assets/ftyguard_v8.so", data: syntheticSoData),
        ])
        XCTAssertEqual(JarDexAnalyzer.extractFtyShiftKey(from: ftyJarData), ftyKeyData)

        let plainExtJson = #"{"site":"https://fty-guard.v10.test","token":"v10_ok"}"#
        let encryptedFtyExt = V10SyntheticBinaryHelper.encodeFtyShiftedExt(plainExtJson, key: ftyKeyData)
        XCTAssertTrue(encryptedFtyExt.hasPrefix("fty_0_0_"))
        XCTAssertEqual(
            JarDexAnalyzer.decodeGuardExtension(encryptedFtyExt, jarData: ftyJarData),
            plainExtJson,
            "decodeGuardExtension must decrypt FTY fty_0_0_ shifted RC4 payload back to exact plaintext JSON"
        )

        let b64Ext = Data(plainExtJson.utf8).base64EncodedString()
        XCTAssertEqual(
            JarDexAnalyzer.decodeGuardExtension(b64Ext, jarData: nil),
            plainExtJson,
            "decodeGuardExtension must decode standard Base64 JSON"
        )
        XCTAssertEqual(
            JarDexAnalyzer.decodeGuardExtension(plainExtJson, jarData: ftyJarData),
            plainExtJson,
            "decodeGuardExtension must return already-plain JSON unchanged"
        )

        // 3D. MacCmsHtmlFallbackSource 6V recognition, magnet/ed2k detail parsing, and multi-origin failover
        let sixVSite = CmsSite(
            key: "v10_sixv",
            name: "6V电影",
            type: 3,
            api: "csp_SixV",
            ext: #"{"urls":["https://sixv-origin1.v10.test","https://sixv-origin2.v10.test"]}"#
        )
        let sixVGuardSite = CmsSite(key: "v10_sixvg", name: "6V Guard", type: 3, api: "csp_SixVGuard")
        XCTAssertTrue(MacCmsHtmlFallbackSource.supports(sixVSite))
        XCTAssertTrue(MacCmsHtmlFallbackSource.supports(sixVGuardSite))
        XCTAssertTrue(MacCmsHtmlFallbackSource.isSixVSite(sixVSite))
        XCTAssertTrue(MacCmsHtmlFallbackSource.isSixVSite(sixVGuardSite))

        let sixVHomeHtml = """
        <nav>
          <a href="/kehuanpian/">科幻片</a>
          <a href="/dongzuopian/">动作片</a>
        </nav>
        <ul>
          <li>
            <a href="/kehuanpian/202601.html" title="星际特工">
              <img src="/uploads/star_agent.jpg" alt="星际特工" />
            </a>
          </li>
        </ul>
        """
        let sixVDetailHtml = """
        <html><body>
          <h1>星际特工</h1>
          <div class="desc">星际科幻动作大片完整介绍</div>
          <a href="magnet:?xt=urn:btih:0123456789ABCDEF0123456789ABCDEF01234567&amp;dn=StarAgent">星际特工.4K.mkv</a>
          <a href="ed2k://|file|StarAgent.1080p.mkv|1234567890|ABCDEF0123456789ABCDEF0123456789|/">星际特工.1080p.mkv</a>
        </body></html>
        """
        let origin1Hits = V10LockedBox<Int>(0)
        let origin2Hits = V10LockedBox<Int>(0)
        V10MockURLProtocol.setHandler { req in
            guard let url = req.url, let host = url.host?.lowercased() else {
                return .text("Not Found", statusCode: 404)
            }
            if host == "sixv-origin1.v10.test" {
                origin1Hits.withLock { $0 += 1 }
                return .text("Internal Server Error", statusCode: 500)
            }
            if host == "sixv-origin2.v10.test" {
                origin2Hits.withLock { $0 += 1 }
                if url.path.contains("/kehuanpian/202601.html") {
                    return .text(sixVDetailHtml, statusCode: 200)
                }
                return .text(sixVHomeHtml, statusCode: 200)
            }
            return .text("Not Found", statusCode: 404)
        }
        let sixVSession = makeMockSession()
        defer { sixVSession.invalidateAndCancel() }
        let htmlFallback = MacCmsHtmlFallbackSource(session: sixVSession)

        let sixVHome = try await htmlFallback.fetchHome(site: sixVSite)
        XCTAssertGreaterThanOrEqual(origin1Hits.value, 1, "Failover must attempt origin 1 first")
        XCTAssertGreaterThanOrEqual(origin2Hits.value, 1, "Failover must automatically retry origin 2 after origin 1 500")
        XCTAssertEqual(sixVHome.categories.map(\.id), ["kehuanpian", "dongzuopian"])
        let firstSixVVideo = try XCTUnwrap(sixVHome.listing.videos.first)
        XCTAssertEqual(firstSixVVideo.title, "星际特工")
        XCTAssertEqual(firstSixVVideo.id, "https://sixv-origin2.v10.test/kehuanpian/202601.html")

        let sixVDetail = try await htmlFallback.fetchDetail(site: sixVSite, video: firstSixVVideo)
        let magnetLine = try XCTUnwrap(sixVDetail.lines.first(where: { $0.name == "磁力链接" }))
        XCTAssertTrue(magnetLine.episodes.first?.url.hasPrefix("magnet:?xt=urn:btih:") == true)
        let ed2kLine = try XCTUnwrap(sixVDetail.lines.first(where: { $0.name == "电驴链接" }))
        XCTAssertTrue(ed2kLine.episodes.first?.url.hasPrefix("ed2k://|file|") == true)

        // 3E. CmsClient non-HTTP MacCMS hard guard
        V10MockURLProtocol.setHandler { _ in
            .text("Not Found", statusCode: 404)
        }
        let guardSession = makeMockSession()
        defer { guardSession.invalidateAndCancel() }
        let cmsClient = CmsClient(timeoutSeconds: 4, session: guardSession, latencyTracker: SiteLatencyTracker())
        let badCspSite = CmsSite(
            key: "bad_csp",
            name: "异常源",
            type: 3,
            api: "csp_UnmappedUnknown",
            jar: "https://fail-jar.v10.test/empty.jar"
        )
        do {
            _ = try await cmsClient.fetchHome(site: badCspSite)
            XCTFail("Non-HTTP csp_UnmappedUnknown site with 404 JAR must throw instead of succeeding")
        } catch {
            let msg = error.localizedDescription
            XCTAssertFalse(
                msg.contains("无效的 HTTP(S) 地址") || msg.contains("?ac=list"),
                "Non-HTTP CSP site must NEVER fall through into MacCMS ?ac=list (got: \(msg))"
            )
            if case MarcoError.unsupportedSite = error {
                // Expected hard guard error
            } else {
                XCTFail("Expected MarcoError.unsupportedSite, got: \(error)")
            }
        }

        // 3F. SourceHealthProbeService verification error guard + CspBridge.isGuideOrDirectorySite
        XCTAssertEqual(
            SourceHealthProbeService.classifySiteError(
                MarcoError.scriptExecutionFailed("需要人机验证（drpy_verification_required）")
            ),
            .unreachable(reason: "需要网页验证码验证")
        )

        let captchaJsSpider = """
        module.exports = {
          init: function(ext) {},
          homeContent: function(filter) {
            return JSON.stringify({ class: [], list: [] });
          },
          searchContent: function(wd, quick, pg) {
            throw new Error("需要人机验证（drpy_verification_required）");
          }
        };
        """
        V10MockURLProtocol.setHandler { req in
            if req.url?.host?.lowercased() == "captcha.v10.test" {
                return .text(captchaJsSpider, statusCode: 200, contentType: "application/javascript")
            }
            return .text("Not Found", statusCode: 404)
        }
        let probeSession = makeMockSession()
        defer { probeSession.invalidateAndCancel() }
        let probeClient = CmsClient(timeoutSeconds: 4, session: probeSession, latencyTracker: SiteLatencyTracker())
        defer { probeClient.clearDetailCaches() }
        let probeService = SourceHealthProbeService(cmsClient: probeClient)
        let captchaSite = CmsSite(
            key: "v10_captcha_probe",
            name: "人机验证测试源",
            type: 3,
            api: "https://captcha.v10.test/verify_spider.js",
            searchable: true
        )
        let probeResults = await probeService.probeSites(
            sites: [captchaSite],
            maxConcurrency: 1,
            perSiteTimeoutSeconds: 4.0,
            persistResults: false
        )
        XCTAssertEqual(
            probeResults["v10_captcha_probe"]?.status,
            .unreachable(reason: "需要网页验证码验证"),
            "Empty home + verification-gated search must classify as .unreachable(需要网页验证码验证), NOT .empty"
        )

        XCTAssertTrue(
            CspBridge.isGuideOrDirectorySite(
                CmsSite(key: "g1", name: "片单 | <修复夸父扫码>", type: 3, api: "csp_CustomGuide")
            )
        )
        XCTAssertTrue(
            CspBridge.isGuideOrDirectorySite(
                CmsSite(key: "g2", name: "豆瓣榜单", type: 3, api: "csp_Custom")
            )
        )
        XCTAssertTrue(
            CspBridge.isGuideOrDirectorySite(
                CmsSite(key: "g3", name: "热播推荐", type: 3, api: "csp_Douban")
            )
        )
        XCTAssertTrue(
            CspBridge.isGuideOrDirectorySite(
                CmsSite(key: "g4", name: "云盘中心", type: 3, api: "csp_MyDrive")
            )
        )
        XCTAssertFalse(
            CspBridge.isGuideOrDirectorySite(
                CmsSite(key: "v1", name: "极速蓝光影视", type: 1, api: "https://vod.v10.test/api.php/provide/vod/")
            )
        )
    }

    // MARK: - Module 5: Privacy Space Full Dual-Profile Isolation & One-Click Outer Import

    func testV10Module5_PrivacySpaceFullDualProfileIsolationAndOneClickOuterImport() throws {
        let suiteName = "com.pilipala.marcoMovie.v10.dualprofile.\(UUID().uuidString)"
        let sharedKeychain = InMemoryKeychainStore()
        let setup = makeIsolatedStorage(name: "v10_dual_profile", keychain: sharedKeychain, suiteName: suiteName)
        let storage = setup.storage
        let storageDir = setup.directory
        defer { setup.defaults.removePersistentDomain(forName: suiteName) }

        // 5A. Populate rich Outer Public Space
        XCTAssertFalse(storage.isPrivateSpaceActive)
        let outerSectionOrder = ["source_updates", "watch_history", "disc_editorial_picks"]
        let outerHiddenSections = ["disc_mood_capsules"]
        let outerDriveOrder = ["uc", "quark", "ali", "baidu", "115", "pikpak"]
        storage.updatePreferences { prefs in
            prefs.appThemeMode = .dark
            prefs.ambientTheme = "nebula"
            prefs.homeSectionOrder = outerSectionOrder
            prefs.homeSectionHidden = outerHiddenSections
            prefs.playerKernel = "mpv_native"
            prefs.playSpeed = 1.5
            prefs.skipIntroSec = 90
            prefs.netdiskDriveOrder = outerDriveOrder
            prefs.selectedSiteKey = "pub_site_1"
            prefs.preferredSiteKey = "pub_site_1"
            prefs.tmdbApiMirror = "https://tmdb-pub.v10.test"
            prefs.tmdbImageMirror = "https://img-pub.v10.test"
        }
        storage.saveDanmuSettings(
            DanmuSettings(
                enabled: true,
                serverUrls: "https://dm-pub.v10.test",
                appId: "pub_dm_app",
                appSecret: "pub_dm_sec",
                opacity: 0.72
            )
        )
        try storage.saveSpiderGatewayConfig(
            SpiderGatewayConfig(
                enabled: true,
                baseUrl: "https://gw-pub.v10.test",
                deviceName: "OuterMac",
                token: "pub_gw_tok"
            )
        )
        storage.updateUserProfile { profile in
            profile.nickname = "外部用户"
            profile.bio = "公开家庭影院"
            profile.presetAvatarId = "neon_director"
        }
        storage.saveSiteOverrides([
            "pub_site_1": SiteOverride(name: "外部重命名源", hidden: false),
        ])
        storage.savePickerSiteOrder(["pub_site_1", "pub_site_2"])
        storage.savePickerRemovedSites(["pub_removed_1"])
        storage.saveTmdbApiKey("pub_tmdb_key")

        let pubQuarkCred = "__pus=pubQuarkPusToken123456; __puus=pubQuarkPuusToken789012"
        let pubUcCred = "__pus=pubUcPusToken123456; __puus=pubUcPuusToken789012"
        let pubAliCred = "a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6"
        let pubBaiduCred = "BDUSS=pubBaiduSessionToken99887766; STOKEN=pubStoken112233"
        let pub115Cred = "UID=123456_A1_1700000000; CID=pub115cidabcdef; SEID=pub115seid1234567890"
        let pubPikpakCred = "Bearer pubPikpakOpaqueAccessToken1234567890"
        try storage.setNetdiskCredential(pubQuarkCred, for: "quark")
        try storage.setNetdiskCredential(pubUcCred, for: "uc")
        try storage.setNetdiskCredential(pubAliCred, for: "ali")
        try storage.setNetdiskCredential(pubBaiduCred, for: "baidu")
        try storage.setNetdiskCredential(pub115Cred, for: "115")
        try storage.setNetdiskCredential(pubPikpakCred, for: "pikpak")

        let sameSubUrl = "https://same.v10.test/sub.json"
        let pubSubJson = """
        {
          "sites": [
            { "key": "pub_vod_1", "name": "公开主力片源", "type": 1, "api": "https://pub-vod.v10.test/api.php/provide/vod/" }
          ]
        }
        """
        let (pubSubEntry, _) = try storage.upsertSubscription(
            name: "公开主力仓",
            url: sameSubUrl,
            rawContent: pubSubJson,
            group: "默认分组",
            isPrivate: false,
            enabled: true
        )
        let pubScopedSiteKey = CmsSite.canonicalScopedKey(rawKey: "pub_vod_1", subscriptionId: pubSubEntry.id)

        storage.upsertStandaloneLiveSource(
            StandaloneLiveSource(
                id: "live_pub_1",
                name: "公开直播频道",
                url: "https://live-pub.v10.test/channels.m3u",
                isPrivate: false
            )
        )
        storage.upsertEmbyAccount(
            EmbyAccount(
                key: "emby_pub_1",
                label: "公开 Emby",
                baseUrl: "https://emby-pub.v10.test",
                username: "pubuser",
                userId: "u_pub_1",
                allowCloudSync: true,
                isPrivate: false
            )
        )
        storage.setEmbyAccessToken("pub_emby_secret_tok", forAccountId: "emby_pub_1")

        let pubMediaAcc = MediaLibraryAccount(
            kind: .webdav,
            key: "ml_pub_1",
            label: "公开 WebDAV 媒体库",
            baseUrl: "https://ml-pub.v10.test/dav/",
            username: "davpub",
            isPrivate: false
        )
        storage.upsertMediaLibraryAccount(pubMediaAcc)
        try storage.setMediaLibrarySecret("pub_webdav_pass_123", for: pubMediaAcc)

        storage.upsertWatchHistory(
            WatchHistoryItem(
                site: pubScopedSiteKey,
                id: "pub_vid_1",
                title: "公开影片记录",
                subscriptionId: pubSubEntry.id,
                position: 120,
                duration: 3600,
                updated: 1_700_000_001
            )
        )

        // 5B. Switch into Privacy Space -> must start 100% isolated from Outer Space
        storage.setActiveSpace(isPrivate: true)
        XCTAssertTrue(storage.isPrivateSpaceActive)
        XCTAssertEqual(storage.tmdbApiKey(), "", "Privacy Space must NOT inherit outer TMDB key")
        XCTAssertEqual(storage.danmuSettings().appSecret, "", "Privacy Space must NOT inherit outer danmu secret")
        XCTAssertEqual(storage.danmuSettings().appId, "")
        XCTAssertEqual(storage.spiderGatewayConfig().token, "", "Privacy Space must NOT inherit outer gateway token")
        XCTAssertEqual(storage.spiderGatewayConfig().baseUrl, "")
        XCTAssertEqual(storage.netdiskCredential(for: "quark"), "", "Privacy Space must NOT inherit outer netdisk cookies")
        XCTAssertTrue(storage.loggedInNetdiskDrives().isEmpty)
        XCTAssertNotEqual(storage.userProfile().nickname, "外部用户")
        XCTAssertEqual(storage.preferences().selectedSiteKey, "")
        XCTAssertEqual(storage.preferences().appThemeMode, .dark)
        XCTAssertTrue(storage.siteOverrides().isEmpty)
        XCTAssertTrue(storage.pickerSiteOrder().isEmpty)
        XCTAssertTrue(storage.pickerRemovedSites().isEmpty)
        XCTAssertTrue(storage.watchHistory().isEmpty)

        // Write completely independent Privacy Space profile, secrets, sources & SAME subscription URL
        storage.updatePreferences { prefs in
            prefs.appThemeMode = .light
            prefs.ambientTheme = "frost"
            prefs.homeSectionOrder = ["watch_history", "source_updates"]
            prefs.homeSectionHidden = ["disc_hot_stream"]
            prefs.playerKernel = "avplayer"
            prefs.playSpeed = 2.0
            prefs.selectedSiteKey = "priv_site_only"
            prefs.preferredSiteKey = "priv_site_only"
            prefs.tmdbApiMirror = "https://tmdb-priv.v10.test"
            prefs.tmdbImageMirror = "https://img-priv.v10.test"
        }
        storage.saveDanmuSettings(
            DanmuSettings(
                enabled: true,
                serverUrls: "https://dm-priv.v10.test",
                appId: "priv_dm_app",
                appSecret: "priv_dm_sec"
            )
        )
        try storage.saveSpiderGatewayConfig(
            SpiderGatewayConfig(
                enabled: true,
                baseUrl: "https://gw-priv.v10.test",
                deviceName: "VaultPhone",
                token: "priv_gw_tok"
            )
        )
        storage.saveTmdbApiKey("priv_tmdb_key")
        let privQuarkCred = "__pus=privQuarkPusToken654321; __puus=privQuarkPuusToken210987"
        try storage.setNetdiskCredential(privQuarkCred, for: "quark")
        storage.updateUserProfile { profile in
            profile.nickname = "隐私分身"
            profile.bio = "独立暗室"
            profile.presetAvatarId = "midnight_owl"
        }
        storage.saveSiteOverrides([
            "priv_site_only": SiteOverride(name: "私密重命名源", hidden: false),
        ])
        storage.savePickerSiteOrder(["priv_site_only"])
        storage.savePickerRemovedSites(["priv_removed_1"])

        let privSubJson = """
        {
          "sites": [
            { "key": "priv_vod_1", "name": "隐私专属片源", "type": 1, "api": "https://priv-vod.v10.test/api.php/provide/vod/" }
          ]
        }
        """
        let (privSubEntry, _) = try storage.upsertSubscription(
            name: "隐私专属仓",
            url: sameSubUrl,
            rawContent: privSubJson,
            group: "隐私空间",
            isPrivate: true,
            enabled: true
        )
        XCTAssertNotEqual(privSubEntry.id, pubSubEntry.id, "Same URL in public vs private space must create independent subscriptions")
        XCTAssertEqual(storage.subscriptions().count, 2)
        let privScopedSiteKey = CmsSite.canonicalScopedKey(rawKey: "priv_vod_1", subscriptionId: privSubEntry.id)

        storage.upsertStandaloneLiveSource(
            StandaloneLiveSource(
                id: "live_priv_1",
                name: "隐私自建直播",
                url: "https://live-priv.v10.test/channels.m3u",
                isPrivate: true
            )
        )
        storage.upsertEmbyAccount(
            EmbyAccount(
                key: "emby_priv_1",
                label: "隐私 Emby",
                baseUrl: "https://emby-priv.v10.test",
                username: "privuser",
                userId: "u_priv_1",
                allowCloudSync: true,
                isPrivate: true
            )
        )
        storage.setEmbyAccessToken("priv_emby_secret_tok", forAccountId: "emby_priv_1")
        let privMediaAcc = MediaLibraryAccount(
            kind: .smb2,
            key: "ml_priv_1",
            label: "隐私 NAS 媒体库",
            host: "nas-priv.v10.test",
            shareName: "vault",
            username: "smbpriv",
            isPrivate: true
        )
        storage.upsertMediaLibraryAccount(privMediaAcc)
        try storage.setMediaLibrarySecret("priv_smb_pass_999", for: privMediaAcc)

        storage.upsertWatchHistory(
            WatchHistoryItem(
                site: privScopedSiteKey,
                id: "priv_vid_1",
                title: "隐私专属影片",
                subscriptionId: privSubEntry.id,
                position: 300,
                duration: 1800,
                updated: 1_700_000_002
            )
        )
        storage.toggleFavorite(
            site: privScopedSiteKey,
            video: CmsVideo(id: "priv_fav_1", title: "隐私珍藏剧集"),
            isPrivateSpace: true
        )

        // 5C. Backup & WebDAV cloud sync exports contain ZERO private data even while Privacy Space is active
        let backupJson = try storage.exportBackupJson()
        XCTAssertTrue(backupJson.contains("公开影片记录"))
        XCTAssertTrue(backupJson.contains("pub_vod_1"))
        XCTAssertFalse(backupJson.contains("隐私专属影片"))
        XCTAssertFalse(backupJson.contains("隐私珍藏剧集"))
        XCTAssertFalse(backupJson.contains("priv_vod_1"))
        XCTAssertFalse(backupJson.contains("priv_site_only"))
        XCTAssertFalse(backupJson.contains("tmdb-priv.v10.test"))
        XCTAssertFalse(backupJson.contains("emby_priv_1"))
        XCTAssertFalse(backupJson.contains("live_priv_1"))

        let webdavSync = WebDavSyncService(storage: storage)
        let syncPayload = try webdavSync.exportSyncPayload()
        XCTAssertTrue(syncPayload.contains("公开影片记录"))
        XCTAssertTrue(syncPayload.contains("emby_pub_1"))
        XCTAssertFalse(syncPayload.contains("隐私专属影片"))
        XCTAssertFalse(syncPayload.contains("隐私珍藏剧集"))
        XCTAssertFalse(syncPayload.contains("priv_vod_1"))
        XCTAssertFalse(syncPayload.contains("emby_priv_1"))
        XCTAssertFalse(syncPayload.contains("live_priv_1"))

        // 5D. NetdiskCredentialSyncBridge strict dual-profile credential injection
        let privNetdiskSite = CmsSite(
            key: "priv_quark_site",
            name: "隐私夸克",
            type: 3,
            api: "csp_Wogg",
            ext: #"{"quark_cookie":""}"#,
            isPrivate: true
        )
        let injectedPrivActive = NetdiskCredentialSyncBridge.injectNetdiskCredentials(
            into: privNetdiskSite,
            storage: storage
        )
        XCTAssertTrue(
            injectedPrivActive.ext.contains("privQuarkPusToken654321"),
            "Privacy Space active must inject private Quark cookie into private site"
        )
        XCTAssertFalse(
            injectedPrivActive.ext.contains("pubQuarkPusToken123456"),
            "Outer Quark cookie must NEVER leak into private site"
        )

        // 5E. Switch back to Outer Space -> private site untouched & EVERY outer field 100% intact
        storage.setActiveSpace(isPrivate: false)
        XCTAssertFalse(storage.isPrivateSpaceActive)

        let untouchedPrivWhenPublic = NetdiskCredentialSyncBridge.injectNetdiskCredentials(
            into: privNetdiskSite,
            storage: storage
        )
        XCTAssertEqual(
            untouchedPrivWhenPublic.ext,
            privNetdiskSite.ext,
            "Private site must remain untouched when Outer Space is active"
        )

        let pubNetdiskSite = CmsSite(
            key: "pub_quark_site",
            name: "公开夸克",
            type: 3,
            api: "csp_Wogg",
            ext: #"{"quark_cookie":""}"#,
            isPrivate: false
        )
        let injectedPub = NetdiskCredentialSyncBridge.injectNetdiskCredentials(
            into: pubNetdiskSite,
            storage: storage
        )
        XCTAssertTrue(injectedPub.ext.contains("pubQuarkPusToken123456"))
        XCTAssertFalse(injectedPub.ext.contains("privQuarkPusToken654321"))

        XCTAssertEqual(storage.preferences().appThemeMode, .dark)
        XCTAssertEqual(storage.preferences().homeSectionOrder, outerSectionOrder)
        XCTAssertEqual(storage.preferences().homeSectionHidden, outerHiddenSections)
        XCTAssertEqual(storage.preferences().playerKernel, "mpv_native")
        XCTAssertEqual(storage.preferences().netdiskDriveOrder, outerDriveOrder)
        XCTAssertEqual(storage.preferences().selectedSiteKey, "pub_site_1")
        XCTAssertEqual(storage.preferences().tmdbApiMirror, "https://tmdb-pub.v10.test")
        XCTAssertEqual(storage.danmuSettings().appId, "pub_dm_app")
        XCTAssertEqual(storage.danmuSettings().appSecret, "pub_dm_sec")
        XCTAssertEqual(storage.spiderGatewayConfig().token, "pub_gw_tok")
        XCTAssertEqual(storage.userProfile().nickname, "外部用户")
        XCTAssertEqual(storage.siteOverrides()["pub_site_1"]?.name, "外部重命名源")
        XCTAssertEqual(storage.pickerSiteOrder(), ["pub_site_1", "pub_site_2"])
        XCTAssertEqual(storage.pickerRemovedSites(), ["pub_removed_1"])
        XCTAssertEqual(storage.tmdbApiKey(), "pub_tmdb_key")
        XCTAssertTrue(storage.netdiskCredential(for: "quark").contains("pubQuarkPusToken123456"))
        XCTAssertTrue(storage.netdiskCredential(for: "uc").contains("pubUcPusToken123456"))
        XCTAssertTrue(storage.netdiskCredential(for: "ali").contains(pubAliCred))
        XCTAssertTrue(storage.netdiskCredential(for: "baidu").contains("pubBaiduSessionToken99887766"))
        XCTAssertTrue(storage.netdiskCredential(for: "115").contains("pub115cidabcdef"))
        XCTAssertTrue(storage.netdiskCredential(for: "pikpak").contains("pubPikpakOpaqueAccessToken1234567890"))
        XCTAssertEqual(storage.embyAccessToken(forAccountId: "emby_pub_1"), "pub_emby_secret_tok")
        XCTAssertEqual(storage.mediaLibrarySecret(for: pubMediaAcc), "pub_webdav_pass_123")
        XCTAssertEqual(storage.standaloneLiveSources(isPrivate: false).map(\.id), ["live_pub_1"])
        XCTAssertEqual(storage.watchHistory().map(\.title), ["公开影片记录"])

        // 5F. Flush & cold reload from disk -> verify ALL 8 private JSON files & private Keychain slots persisted
        storage.flushPendingDiskWrites()
        let expectedPrivateFiles = [
            "private_preferences.json",
            "private_danmu_settings.json",
            "private_spider_gateway.json",
            "private_user_profile.json",
            "private_site_overrides.json",
            "private_picker_site_order.json",
            "private_picker_removed_sites.json",
            "private_history.json",
        ]
        for fileName in expectedPrivateFiles {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: storageDir.appendingPathComponent(fileName).path),
                "Expected persisted dual-profile file \(fileName) on disk"
            )
        }

        let reloaded = IOSStorageManager(
            storageDirectory: storageDir,
            keychain: sharedKeychain,
            defaults: setup.defaults
        )
        reloaded.setActiveSpace(isPrivate: true)
        XCTAssertEqual(reloaded.preferences().appThemeMode, .light)
        XCTAssertEqual(reloaded.preferences().selectedSiteKey, "priv_site_only")
        XCTAssertEqual(reloaded.preferences().tmdbApiMirror, "https://tmdb-priv.v10.test")
        XCTAssertEqual(reloaded.danmuSettings().appId, "priv_dm_app")
        XCTAssertEqual(reloaded.danmuSettings().appSecret, "priv_dm_sec")
        XCTAssertEqual(reloaded.spiderGatewayConfig().token, "priv_gw_tok")
        XCTAssertEqual(reloaded.userProfile().nickname, "隐私分身")
        XCTAssertEqual(reloaded.siteOverrides()["priv_site_only"]?.name, "私密重命名源")
        XCTAssertEqual(reloaded.pickerSiteOrder(), ["priv_site_only"])
        XCTAssertEqual(reloaded.pickerRemovedSites(), ["priv_removed_1"])
        XCTAssertEqual(reloaded.tmdbApiKey(), "priv_tmdb_key")
        XCTAssertTrue(reloaded.netdiskCredential(for: "quark").contains("privQuarkPusToken654321"))
        XCTAssertEqual(reloaded.watchHistory().map(\.title), ["隐私专属影片"])
        XCTAssertEqual(reloaded.privateFavorites().map(\.title), ["隐私珍藏剧集"])
        XCTAssertEqual(reloaded.embyAccessToken(forAccountId: "emby_priv_1"), "priv_emby_secret_tok")
        XCTAssertEqual(reloaded.mediaLibrarySecret(for: privMediaAcc), "priv_smb_pass_999")

        // 5G. One-click importOuterSettingsIntoPrivacySpace across ALL 5 scopes

        // Scope 1: .allSettingsOnly (copies settings/secrets, preserves selectedSiteKey, does NOT clone sources;
        // subsequent mutations in Privacy Space do NOT affect Outer Space)
        let resAllSettings = try reloaded.importOuterSettingsIntoPrivacySpace(scope: .allSettingsOnly)
        XCTAssertEqual(resAllSettings.scope, .allSettingsOnly)
        XCTAssertEqual(resAllSettings.copiedNetdiskCount, 6)
        XCTAssertTrue(resAllSettings.copiedTmdbKey)
        XCTAssertEqual(resAllSettings.clonedSubscriptionCount, 0)
        XCTAssertEqual(resAllSettings.clonedLiveCount, 0)
        XCTAssertEqual(resAllSettings.clonedMediaLibraryCount, 0)
        XCTAssertEqual(
            reloaded.preferences().selectedSiteKey,
            "priv_site_only",
            ".allSettingsOnly must preserve Privacy Space's selectedSiteKey"
        )
        XCTAssertEqual(reloaded.preferences().appThemeMode, .dark)
        XCTAssertEqual(reloaded.preferences().homeSectionOrder, outerSectionOrder)
        XCTAssertEqual(reloaded.danmuSettings().appSecret, "pub_dm_sec")
        XCTAssertEqual(reloaded.spiderGatewayConfig().token, "pub_gw_tok")
        XCTAssertEqual(reloaded.tmdbApiKey(), "pub_tmdb_key")
        XCTAssertTrue(reloaded.netdiskCredential(for: "uc").contains("pubUcPusToken123456"))
        XCTAssertFalse(reloaded.subscriptions().contains(where: { $0.id.hasPrefix("priv_clone_") }))

        // Mutate private settings/secrets after import -> Outer Space must stay 100% untouched
        reloaded.updatePreferences { prefs in
            prefs.appThemeMode = .light
            prefs.homeSectionOrder = ["watch_history"]
        }
        reloaded.saveTmdbApiKey("priv_mutated_tmdb_key")
        try reloaded.setNetdiskCredential(
            "__pus=privMutatedQuark999; __puus=privMutatedPuus888",
            for: "quark"
        )
        XCTAssertEqual(reloaded.publicPreferences().appThemeMode, .dark)
        XCTAssertEqual(reloaded.publicPreferences().homeSectionOrder, outerSectionOrder)
        XCTAssertEqual(reloaded.publicTmdbApiKey(), "pub_tmdb_key")
        XCTAssertTrue(reloaded.publicNetdiskCredential(for: "quark").contains("pubQuarkPusToken123456"))

        // Scope 2: .allSettingsAndCloneSources (clones enabled public subs, lives, Emby + token, MediaLibrary + secret;
        // deleting clones leaves outer copies & Keychain tokens 100% intact)
        let resCloneAll = try reloaded.importOuterSettingsIntoPrivacySpace(scope: .allSettingsAndCloneSources)
        XCTAssertEqual(resCloneAll.clonedSubscriptionCount, 1)
        XCTAssertEqual(resCloneAll.clonedLiveCount, 1)
        XCTAssertEqual(resCloneAll.clonedMediaLibraryCount, 2)

        let clonedSubId = "priv_clone_\(pubSubEntry.id)"
        let clonedSub = try XCTUnwrap(reloaded.subscriptions().first(where: { $0.id == clonedSubId }))
        XCTAssertTrue(clonedSub.isPrivate)
        XCTAssertTrue(clonedSub.enabled)

        let clonedLive = try XCTUnwrap(
            reloaded.standaloneLiveSources(isPrivate: true).first(where: { $0.id == "priv_clone_live_pub_1" })
        )
        XCTAssertTrue(clonedLive.isPrivate)

        let clonedEmby = try XCTUnwrap(
            reloaded.embyAccounts(isPrivate: true).first(where: { $0.key == "priv_clone_emby_pub_1" })
        )
        XCTAssertTrue(clonedEmby.isPrivate)
        XCTAssertFalse(clonedEmby.allowCloudSync, "Cloned private Emby must have allowCloudSync == false")
        XCTAssertEqual(
            reloaded.embyAccessToken(forAccountId: clonedEmby.key),
            "pub_emby_secret_tok",
            "Cloned private Emby must copy Keychain access token into its own slot"
        )

        let clonedMl = try XCTUnwrap(
            reloaded.mediaLibraryAccounts(isPrivate: true).first(where: { $0.key == "priv_clone_ml_pub_1" })
        )
        XCTAssertTrue(clonedMl.isPrivate)
        XCTAssertFalse(clonedMl.allowCloudSync)
        XCTAssertEqual(
            reloaded.mediaLibrarySecret(for: clonedMl),
            "pub_webdav_pass_123",
            "Cloned private MediaLibrary must copy Keychain secret into its own slot"
        )

        // Delete cloned copies in Privacy Space -> outer originals & Keychain secrets MUST remain 100% intact
        reloaded.removeSubscription(id: clonedSubId)
        reloaded.deleteStandaloneLiveSource(id: clonedLive.id)
        reloaded.deleteEmbyAccount(key: clonedEmby.key)
        reloaded.deleteMediaLibraryAccount(kind: clonedMl.kind, key: clonedMl.key)

        XCTAssertTrue(reloaded.subscriptions().contains(where: { $0.id == pubSubEntry.id && !$0.isPrivate }))
        XCTAssertTrue(reloaded.standaloneLiveSources(isPrivate: false).contains(where: { $0.id == "live_pub_1" }))
        XCTAssertTrue(reloaded.embyAccounts(isPrivate: false).contains(where: { $0.key == "emby_pub_1" }))
        XCTAssertEqual(reloaded.embyAccessToken(forAccountId: "emby_pub_1"), "pub_emby_secret_tok")
        XCTAssertTrue(reloaded.mediaLibraryAccounts(isPrivate: false).contains(where: { $0.key == "ml_pub_1" }))
        XCTAssertEqual(reloaded.mediaLibrarySecret(for: pubMediaAcc), "pub_webdav_pass_123")

        // Scope 3: .appearanceAndHomeOnly (updates appearance/home without clobbering private playback/netdisk)
        reloaded.updatePreferences { prefs in
            prefs.appThemeMode = .light
            prefs.ambientTheme = "frost"
            prefs.homeSectionOrder = ["watch_history"]
            prefs.homeSectionHidden = []
            prefs.playSpeed = 2.25
            prefs.skipIntroSec = 45
        }
        try reloaded.setNetdiskCredential(
            "__pus=privKeepPlaybackQuark111; __puus=privKeepPlaybackPuus222",
            for: "quark"
        )
        let resAppearance = try reloaded.importOuterSettingsIntoPrivacySpace(scope: .appearanceAndHomeOnly)
        XCTAssertEqual(resAppearance.scope, .appearanceAndHomeOnly)
        XCTAssertEqual(reloaded.preferences().appThemeMode, .dark)
        XCTAssertEqual(reloaded.preferences().ambientTheme, "nebula")
        XCTAssertEqual(reloaded.preferences().homeSectionOrder, outerSectionOrder)
        XCTAssertEqual(reloaded.preferences().homeSectionHidden, outerHiddenSections)
        XCTAssertEqual(reloaded.preferences().playSpeed, 2.25, accuracy: 0.001, "Playback speed must NOT be clobbered")
        XCTAssertEqual(reloaded.preferences().skipIntroSec, 45, "Skip intro must NOT be clobbered")
        XCTAssertTrue(
            reloaded.netdiskCredential(for: "quark").contains("privKeepPlaybackQuark111"),
            "Private netdisk cookie must NOT be clobbered by .appearanceAndHomeOnly"
        )

        // Scope 4: .playbackDanmuAndNetdiskOnly (updates playback/danmu/netdisk without clobbering private theme/home)
        reloaded.updatePreferences { prefs in
            prefs.appThemeMode = .light
            prefs.homeSectionOrder = ["watch_history"]
            prefs.playSpeed = 0.75
            prefs.skipIntroSec = 10
            prefs.playerKernel = "avplayer"
        }
        reloaded.saveDanmuSettings(DanmuSettings(enabled: false, appId: "tmp_priv", appSecret: "tmp_priv_sec"))
        let resPlayback = try reloaded.importOuterSettingsIntoPrivacySpace(scope: .playbackDanmuAndNetdiskOnly)
        XCTAssertEqual(resPlayback.scope, .playbackDanmuAndNetdiskOnly)
        XCTAssertEqual(resPlayback.copiedNetdiskCount, 6)
        XCTAssertEqual(reloaded.preferences().playSpeed, 1.5, accuracy: 0.001)
        XCTAssertEqual(reloaded.preferences().skipIntroSec, 90)
        XCTAssertEqual(reloaded.preferences().playerKernel, "mpv_native")
        XCTAssertEqual(reloaded.danmuSettings().appSecret, "pub_dm_sec")
        XCTAssertTrue(reloaded.netdiskCredential(for: "quark").contains("pubQuarkPusToken123456"))
        XCTAssertEqual(reloaded.preferences().appThemeMode, .light, "Private theme must NOT be clobbered")
        XCTAssertEqual(reloaded.preferences().homeSectionOrder, ["watch_history"], "Private home order must NOT be clobbered")

        // Scope 5: .resetPrivacyDefaults (resets private prefs/danmu/gateway/Keychain while preserving private subs & favorites)
        let resReset = try reloaded.importOuterSettingsIntoPrivacySpace(scope: .resetPrivacyDefaults)
        XCTAssertEqual(resReset.scope, .resetPrivacyDefaults)
        XCTAssertEqual(reloaded.preferences().appThemeMode, .dark)
        XCTAssertEqual(reloaded.preferences().playSpeed, 1.0, accuracy: 0.001)
        XCTAssertEqual(reloaded.preferences().selectedSiteKey, "")
        XCTAssertFalse(reloaded.danmuSettings().enabled)
        XCTAssertEqual(reloaded.danmuSettings().appSecret, "")
        XCTAssertFalse(reloaded.spiderGatewayConfig().enabled)
        XCTAssertEqual(reloaded.spiderGatewayConfig().token, "")
        XCTAssertEqual(reloaded.tmdbApiKey(), "")
        XCTAssertTrue(reloaded.loggedInNetdiskDrives(isPrivate: true).isEmpty)

        // Private subscriptions & private favorites preserved
        XCTAssertTrue(
            reloaded.subscriptions().contains(where: { $0.id == privSubEntry.id && $0.isPrivate }),
            ".resetPrivacyDefaults must preserve private subscriptions"
        )
        XCTAssertEqual(
            reloaded.privateFavorites().map(\.title),
            ["隐私珍藏剧集"],
            ".resetPrivacyDefaults must preserve private favorites"
        )

        // Outer public space still 100% untouched after resetPrivacyDefaults
        reloaded.setActiveSpace(isPrivate: false)
        XCTAssertEqual(reloaded.preferences().appThemeMode, .dark)
        XCTAssertEqual(reloaded.tmdbApiKey(), "pub_tmdb_key")
        XCTAssertEqual(reloaded.danmuSettings().appSecret, "pub_dm_sec")
        XCTAssertEqual(reloaded.spiderGatewayConfig().token, "pub_gw_tok")
        XCTAssertEqual(reloaded.loggedInNetdiskDrives(isPrivate: false).count, 6)
    }
}
