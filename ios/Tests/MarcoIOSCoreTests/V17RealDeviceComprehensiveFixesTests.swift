// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — V17 Real-Device Comprehensive Regression Suite
// Covers all 14 real-device fixes across LoopbackTcpListener & 7 loopback proxies,
// CatVod/CatPaw .js.md5 single-flight import & web sniffer proxy, Quark RFC3986/H5/Single-Flight
// & silent prewarmer, Dolby Vision AVPlayer routing & 16-bit unclamped Profile 5 color math,
// iPad status-bar clearance / responsive layout / zero vertical side dock,
// and ClearLogo 100% OCR / domestic channels / motion-comic isolation / zero-hallucination episodes.

import CryptoKit
import Darwin
import Foundation
import Network
import XCTest
@testable import MarcoIOSCore

#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(CoreText)
import CoreText
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

// MARK: - Isolated V17 Thread-Safe Mock URLProtocol & Sync Helpers

private struct V17MockHttpReply: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let error: URLError.Code?
    let delaySeconds: TimeInterval

    static func json(
        _ object: Any,
        statusCode: Int = 200,
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V17MockHttpReply {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
        var merged = headers
        merged["Content-Type"] = "application/json; charset=utf-8"
        return V17MockHttpReply(
            statusCode: statusCode,
            headers: merged,
            body: data,
            error: nil,
            delaySeconds: delaySeconds
        )
    }

    static func text(
        _ text: String,
        statusCode: Int = 200,
        contentType: String = "text/html; charset=utf-8",
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V17MockHttpReply {
        var merged = headers
        merged["Content-Type"] = contentType
        return V17MockHttpReply(
            statusCode: statusCode,
            headers: merged,
            body: Data(text.utf8),
            error: nil,
            delaySeconds: delaySeconds
        )
    }

    static func data(
        _ body: Data,
        statusCode: Int = 200,
        contentType: String = "application/octet-stream",
        headers: [String: String] = [:],
        delaySeconds: TimeInterval = 0
    ) -> V17MockHttpReply {
        var merged = headers
        merged["Content-Type"] = contentType
        return V17MockHttpReply(
            statusCode: statusCode,
            headers: merged,
            body: body,
            error: nil,
            delaySeconds: delaySeconds
        )
    }

    static func fail(_ code: URLError.Code, delaySeconds: TimeInterval = 0) -> V17MockHttpReply {
        V17MockHttpReply(
            statusCode: 0,
            headers: [:],
            body: Data(),
            error: code,
            delaySeconds: delaySeconds
        )
    }
}

private final class V17MockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: (@Sendable (URLRequest) -> V17MockHttpReply)?
    private static var recordedRequests: [URLRequest] = []

    private let cancelLock = NSLock()
    private var cancelled = false

    static func setHandler(_ newHandler: (@Sendable (URLRequest) -> V17MockHttpReply)?) {
        lock.lock()
        handler = newHandler
        recordedRequests = []
        lock.unlock()
    }

    static func allRequests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.recordedRequests.append(request)
        let activeHandler = Self.handler
        Self.lock.unlock()

        let reply = activeHandler?(request) ?? V17MockHttpReply.text("Not Found", statusCode: 404)
        let deliver: @Sendable () -> Void = { [weak self] in
            guard let self = self else { return }
            self.cancelLock.lock()
            let wasCancelled = self.cancelled
            self.cancelLock.unlock()
            guard !wasCancelled else { return }

            if let errCode = reply.error {
                self.client?.urlProtocol(self, didFailWithError: URLError(errCode))
                return
            }
            let fallbackUrl = URL(string: "https://mock.v17.test/")!
            let url = self.request.url ?? fallbackUrl
            let response = HTTPURLResponse(
                url: url,
                statusCode: reply.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: reply.headers
            )!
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
        cancelLock.lock()
        cancelled = true
        cancelLock.unlock()
    }
}

private final class V17LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T

    init(_ value: T) {
        self.storage = value
    }

    var value: T {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    @discardableResult
    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private final class V17MockSmb2Responder: @unchecked Sendable {
    private final class ConnState: @unchecked Sendable {
        var buffer = Data()
    }

    private let filePayload: Data
    private let queue: DispatchQueue

    init(filePayload: Data, queue: DispatchQueue) {
        self.filePayload = filePayload
        self.queue = queue
    }

    func handleConnection(_ conn: LoopbackTcpConnection) {
        conn.start(queue: queue)
        pump(conn, state: ConnState())
    }

    private func pump(_ conn: LoopbackTcpConnection, state: ConnState) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, isComplete, error in
            if error != nil {
                conn.cancel()
                return
            }
            if let data = data, !data.isEmpty {
                state.buffer.append(data)
            }

            var outgoing = Data()
            while state.buffer.count >= 4 {
                let base = state.buffer.startIndex
                let frameLen = (Int(state.buffer[base + 1]) << 16)
                    | (Int(state.buffer[base + 2]) << 8)
                    | Int(state.buffer[base + 3])
                guard state.buffer.count >= 4 + frameLen else { break }
                let pkt = Data(state.buffer[(base + 4)..<(base + 4 + frameLen)])
                state.buffer = Data(state.buffer[(base + 4 + frameLen)...])
                guard pkt.count >= 64 else { continue }

                let cmd = Self.u16LE(pkt, 12)
                let msgId = Self.u64LE(pkt, 24)
                let reqBody = pkt.subdata(in: 64..<pkt.count)

                switch cmd {
                case 0x0000: // NEGOTIATE
                    var body = Data(count: 65)
                    Self.writeU16LE(&body, 0, 65)
                    Self.writeU16LE(&body, 4, 0x0210)
                    Self.writeU32LE(&body, 32, 65_536)
                    outgoing.append(Self.buildSmb2Frame(command: cmd, messageId: msgId, status: 0, body: body))
                case 0x0001: // SESSION_SETUP
                    var body = Data(count: 8)
                    Self.writeU16LE(&body, 0, 9)
                    outgoing.append(Self.buildSmb2Frame(command: cmd, messageId: msgId, status: 0, body: body))
                case 0x0003: // TREE_CONNECT
                    var body = Data(count: 16)
                    Self.writeU16LE(&body, 0, 16)
                    outgoing.append(Self.buildSmb2Frame(command: cmd, messageId: msgId, status: 0, body: body))
                case 0x0005: // CREATE
                    var body = Data(count: 89)
                    Self.writeU16LE(&body, 0, 89)
                    Self.writeU64LE(&body, 48, UInt64(filePayload.count))
                    for i in 0..<16 { body[64 + i] = UInt8(i + 1) }
                    outgoing.append(Self.buildSmb2Frame(command: cmd, messageId: msgId, status: 0, body: body))
                case 0x0008: // READ
                    let reqLen = reqBody.count >= 8 ? Int(Self.u32LE(reqBody, 4)) : 0
                    let reqOff = reqBody.count >= 16 ? Int(Self.u64LE(reqBody, 8)) : 0
                    if reqOff >= filePayload.count || reqLen <= 0 {
                        var eofBody = Data(count: 8)
                        Self.writeU16LE(&eofBody, 0, 9)
                        outgoing.append(
                            Self.buildSmb2Frame(command: cmd, messageId: msgId, status: 0xC000_0011, body: eofBody)
                        )
                    } else {
                        let end = min(filePayload.count, reqOff + reqLen)
                        let slice = filePayload.subdata(in: reqOff..<end)
                        var body = Data(count: 16 + slice.count)
                        Self.writeU16LE(&body, 0, 17)
                        body[2] = 80 // 64 + 16
                        Self.writeU32LE(&body, 4, UInt32(slice.count))
                        body.replaceSubrange(16..<(16 + slice.count), with: slice)
                        outgoing.append(Self.buildSmb2Frame(command: cmd, messageId: msgId, status: 0, body: body))
                    }
                case 0x0006: // CLOSE
                    var body = Data(count: 60)
                    Self.writeU16LE(&body, 0, 60)
                    outgoing.append(Self.buildSmb2Frame(command: cmd, messageId: msgId, status: 0, body: body))
                default:
                    let body = Data(count: 8)
                    outgoing.append(Self.buildSmb2Frame(command: cmd, messageId: msgId, status: 0, body: body))
                }
            }

            if !outgoing.isEmpty {
                conn.send(content: outgoing, isComplete: false) { [self] sendErr in
                    if sendErr != nil || isComplete {
                        conn.cancel()
                    } else {
                        self.pump(conn, state: state)
                    }
                }
            } else if isComplete {
                conn.cancel()
            } else {
                self.pump(conn, state: state)
            }
        }
    }

    private static func u16LE(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func u32LE(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func u64LE(_ data: Data, _ offset: Int) -> UInt64 {
        UInt64(u32LE(data, offset)) | (UInt64(u32LE(data, offset + 4)) << 32)
    }

    private static func writeU16LE(_ data: inout Data, _ offset: Int, _ val: UInt16) {
        data[offset] = UInt8(val & 0xFF)
        data[offset + 1] = UInt8((val >> 8) & 0xFF)
    }

    private static func writeU32LE(_ data: inout Data, _ offset: Int, _ val: UInt32) {
        data[offset] = UInt8(val & 0xFF)
        data[offset + 1] = UInt8((val >> 8) & 0xFF)
        data[offset + 2] = UInt8((val >> 16) & 0xFF)
        data[offset + 3] = UInt8((val >> 24) & 0xFF)
    }

    private static func writeU64LE(_ data: inout Data, _ offset: Int, _ val: UInt64) {
        writeU32LE(&data, offset, UInt32(val & 0xFFFF_FFFF))
        writeU32LE(&data, offset + 4, UInt32((val >> 32) & 0xFFFF_FFFF))
    }

    private static func buildSmb2Frame(command: UInt16, messageId: UInt64, status: UInt32, body: Data) -> Data {
        let packetLen = 64 + body.count
        var frame = Data(count: 4 + packetLen)
        frame[0] = 0x00
        frame[1] = UInt8((packetLen >> 16) & 0xFF)
        frame[2] = UInt8((packetLen >> 8) & 0xFF)
        frame[3] = UInt8(packetLen & 0xFF)
        frame[4] = 0xFE; frame[5] = 0x53; frame[6] = 0x4D; frame[7] = 0x42
        writeU16LE(&frame, 4 + 4, 64)
        writeU32LE(&frame, 4 + 8, status)
        writeU16LE(&frame, 4 + 12, command)
        writeU32LE(&frame, 4 + 16, 1) // SMB2_FLAGS_SERVER_TO_REDIR
        writeU64LE(&frame, 4 + 24, messageId)
        writeU32LE(&frame, 4 + 36, 1) // treeId
        writeU64LE(&frame, 4 + 40, 1) // sessionId
        frame.replaceSubrange(68..<(68 + body.count), with: body)
        return frame
    }
}

// MARK: - V17 Comprehensive Real-Device Fixes Regression Suite

final class V17RealDeviceComprehensiveFixesTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoIOSV17Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        V17MockURLProtocol.setHandler(nil)
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        NetworkPathTransitionCoordinator.shared.restoreLiveSamplingForTesting()
    }

    override func tearDownWithError() throws {
        V17MockURLProtocol.setHandler(nil)
        TmdbNetworkCoordinator.shared.clearMirrorOverrides()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        NetworkPathTransitionCoordinator.shared.restoreLiveSamplingForTesting()
        if let root = tempRoot {
            try? FileManager.default.removeItem(at: root)
        }
        try super.tearDownWithError()
    }

    // MARK: - Shared Test Utilities (iOS 14.0+ Safe, UIKit-Free)

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V17MockURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    private func makeTempStorage(name: String) throws -> IOSStorageManager {
        let dir = tempRoot.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return IOSStorageManager(storageDirectory: dir, keychain: InMemoryKeychainStore())
    }

    /// iOS 14.0+ safe loopback HTTP GET helper (never calls `URLSession.shared.data(from:/for:)`).
    private func fetchLoopback(
        url: URL,
        headers: [String: String] = [:],
        timeoutSeconds: TimeInterval = 10.0
    ) async throws -> (Data, HTTPURLResponse) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeoutSeconds
        cfg.timeoutIntervalForResource = timeoutSeconds
        cfg.httpShouldSetCookies = false
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSeconds)
        req.httpMethod = "GET"
        req.httpShouldHandleCookies = false
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (data, resp) = try await session.marcoData(for: req)
        let http = try XCTUnwrap(resp as? HTTPURLResponse)
        return (data, http)
    }

    private static func md5Hex(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Builds a minimal valid 20-sector ISO-9660 DVD image containing `VIDEO_TS/VTS_01_1.VOB`.
    private func makeMinimalVideoTsIso(payload: Data) -> Data {
        let sectorSize = 2048
        let payloadSectors = max(1, (payload.count + sectorSize - 1) / sectorSize)
        var image = Data(count: (19 + payloadSectors) * sectorSize)

        func writeU16LE(_ offset: Int, _ val: UInt16) {
            image[offset] = UInt8(val & 0xFF)
            image[offset + 1] = UInt8((val >> 8) & 0xFF)
        }
        func writeU32LE(_ offset: Int, _ val: UInt32) {
            image[offset] = UInt8(val & 0xFF)
            image[offset + 1] = UInt8((val >> 8) & 0xFF)
            image[offset + 2] = UInt8((val >> 16) & 0xFF)
            image[offset + 3] = UInt8((val >> 24) & 0xFF)
        }
        func writeDirRecord(
            at base: Int,
            name: String,
            isDir: Bool,
            extentSector: UInt32,
            dataLength: UInt32
        ) {
            let nameBytes = Array(name.utf8)
            var recLen = 33 + nameBytes.count
            if recLen % 2 == 1 { recLen += 1 }
            image[base] = UInt8(recLen)
            writeU32LE(base + 2, extentSector)
            writeU32LE(base + 10, dataLength)
            image[base + 25] = isDir ? 0x02 : 0x00
            image[base + 32] = UInt8(nameBytes.count)
            for (idx, b) in nameBytes.enumerated() {
                image[base + 33 + idx] = b
            }
        }

        // Sector 16: ISO-9660 Primary Volume Descriptor
        let pvd = 16 * sectorSize
        image[pvd] = 1
        image[pvd + 1] = 0x43 // 'C'
        image[pvd + 2] = 0x44 // 'D'
        image[pvd + 3] = 0x30 // '0'
        image[pvd + 4] = 0x30 // '0'
        image[pvd + 5] = 0x31 // '1'
        writeU16LE(pvd + 128, UInt16(sectorSize))
        writeU32LE(pvd + 158, 17)                 // Root directory sector
        writeU32LE(pvd + 166, UInt32(sectorSize)) // Root directory size

        // Sector 17: Root directory -> VIDEO_TS/
        writeDirRecord(
            at: 17 * sectorSize,
            name: "VIDEO_TS",
            isDir: true,
            extentSector: 18,
            dataLength: UInt32(sectorSize)
        )

        // Sector 18: VIDEO_TS directory -> VTS_01_1.VOB
        writeDirRecord(
            at: 18 * sectorSize,
            name: "VTS_01_1.VOB;1",
            isDir: false,
            extentSector: 19,
            dataLength: UInt32(payload.count)
        )

        // Sector 19+: VOB file payload
        let payloadStart = 19 * sectorSize
        image.replaceSubrange(payloadStart..<(payloadStart + payload.count), with: payload)
        return image
    }

    /// Starts a minimal loopback mock SMB2 responder (`NEGOTIATE`, `SESSION_SETUP`, `TREE_CONNECT`,
    /// `CREATE`, `READ`, `CLOSE`) so `SmbMediaStreamProxy.registerFile` boots its real loopback listener.
    private func startMockSmb2Server(filePayload: Data) async throws -> LoopbackTcpListener {
        let smbQueue = DispatchQueue(label: "com.pilipala.marcoMovie.v17.mock-smb2")
        let responder = V17MockSmb2Responder(filePayload: filePayload, queue: smbQueue)
        return try await LoopbackTcpListener.start(
            queue: smbQueue,
            loopbackOnly: true
        ) { conn in
            responder.handleConnection(conn)
        }
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    private func encodePng(_ cgImage: CGImage) throws -> Data {
        let mutable = NSMutableData()
        let pngType: CFString
        #if canImport(UniformTypeIdentifiers)
        pngType = UTType.png.identifier as CFString
        #else
        pngType = "public.png" as CFString
        #endif
        let dest = try XCTUnwrap(
            CGImageDestinationCreateWithData(mutable as CFMutableData, pngType, 1, nil)
        )
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return mutable as Data
    }

    /// Generates a 2-character square-ish transparent logo (`aspect ~ 1.15`, `transparentRatio ~ 0.28`)
    /// with 1 opaque corner block and 3 transparent corners to verify strict validator acceptance.
    private func makeTwoCharSquareLogoWithOneOpaqueCornerPng() throws -> Data {
        let width = 340
        let height = 280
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
        ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        // Main emblem centered with trimmed width ~280, trimmed height ~243 => aspect ~1.15, transparentRatio ~0.28
        ctx.fill(CGRect(x: 30, y: 18, width: 280, height: 243))
        // Add 1 opaque top-left corner decorative flourish (<= 1 opaque corner block allowed in strict mode)
        ctx.fill(CGRect(x: 0, y: height - 8, width: 8, height: 8))
        let cg = try XCTUnwrap(ctx.makeImage())
        return try encodePng(cg)
    }

    /// Generates an edge-to-edge solid opaque rectangular banner PNG (must fail strict validation).
    private func makeSolidBannerPng(width: Int = 520, height: Int = 140) throws -> Data {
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
        ctx.setFillColor(red: 0.14, green: 0.18, blue: 0.28, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())
        return try encodePng(cg)
    }
    #endif

    #if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO)
    /// Renders a real transparent wordmark PNG via CoreText (`PingFangSC-Semibold` / `Helvetica-Bold`)
    /// with crisp stroke contrast and generous transparent margins for Vision OCR verification.
    private func makeCoreTextWordmarkPng(
        text: String,
        fontName: String,
        fontSize: CGFloat,
        width: Int,
        height: Int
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
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr as CFAttributedString)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let drawX = max(16.0, (CGFloat(width) - lineWidth) / 2.0)
        let drawY = max(16.0, (CGFloat(height) - (ascent + descent)) / 2.0 + descent)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: drawX, y: drawY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
        let cg = try XCTUnwrap(ctx.makeImage())
        return try encodePng(cg)
    }
    #endif

    // MARK: - Test 01: LoopbackTcpListener (NW + POSIX BSD) & All 7 Loopback Proxies

    func test01_AllSevenLoopbackProxiesStartWithoutEinvalAndStreamOverNwAndPosixBsd() async throws {
        // 1A. Loopback host & endpoint ACL guards
        XCTAssertTrue(LoopbackTcpListener.isLoopbackHostString("127.0.0.1"))
        XCTAssertTrue(LoopbackTcpListener.isLoopbackHostString("::1"))
        XCTAssertTrue(LoopbackTcpListener.isLoopbackHostString("[::1]"))
        XCTAssertTrue(LoopbackTcpListener.isLoopbackHostString("::1%lo0"))
        XCTAssertTrue(LoopbackTcpListener.isLoopbackHostString("::ffff:127.0.0.1"))
        XCTAssertTrue(LoopbackTcpListener.isLoopbackHostString("localhost"))
        XCTAssertFalse(LoopbackTcpListener.isLoopbackHostString(nil))
        XCTAssertFalse(LoopbackTcpListener.isLoopbackHostString(""))
        XCTAssertFalse(LoopbackTcpListener.isLoopbackHostString("10.20.30.40"))
        XCTAssertFalse(LoopbackTcpListener.isLoopbackHostString("172.16.0.10"))
        XCTAssertFalse(LoopbackTcpListener.isLoopbackHostString("203.0.113.5"))
        XCTAssertFalse(LoopbackTcpListener.isLoopbackHostString("2001:db8::1"))

        let epLoopV4 = NWEndpoint.hostPort(host: .ipv4(try XCTUnwrap(IPv4Address("127.0.0.1"))), port: .http)
        let epLoopV6 = NWEndpoint.hostPort(host: .ipv6(try XCTUnwrap(IPv6Address("::1"))), port: .http)
        let epLoopName = NWEndpoint.hostPort(host: .name("localhost", nil), port: .http)
        let epLanV4 = NWEndpoint.hostPort(host: .ipv4(try XCTUnwrap(IPv4Address("10.20.30.40"))), port: .http)
        let epPubV4 = NWEndpoint.hostPort(host: .ipv4(try XCTUnwrap(IPv4Address("203.0.113.5"))), port: .http)
        let epPubV6 = NWEndpoint.hostPort(host: .ipv6(try XCTUnwrap(IPv6Address("2001:db8::1"))), port: .http)
        XCTAssertTrue(LoopbackTcpListener.isLoopbackEndpoint(epLoopV4))
        XCTAssertTrue(LoopbackTcpListener.isLoopbackEndpoint(epLoopV6))
        XCTAssertTrue(LoopbackTcpListener.isLoopbackEndpoint(epLoopName))
        XCTAssertFalse(LoopbackTcpListener.isLoopbackEndpoint(epLanV4))
        XCTAssertFalse(LoopbackTcpListener.isLoopbackEndpoint(epPubV4))
        XCTAssertFalse(LoopbackTcpListener.isLoopbackEndpoint(epPubV6))

        // 1B. LoopbackTcpListener real HTTP roundtrip over BOTH .nwListenerOnly AND .posixBsdOnly
        let testQueue = DispatchQueue(label: "com.pilipala.marcoMovie.v17.loopback-test")
        for mode in [LoopbackTcpListener.TransportMode.nwListenerOnly, .posixBsdOnly] {
            let expectedBody = Data("v17-loopback-\(mode.rawValue)-payload".utf8)
            let listener = try await LoopbackTcpListener.start(
                queue: testQueue,
                loopbackOnly: true,
                transportMode: mode
            ) { conn in
                conn.start(queue: testQueue)
                conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, err in
                    guard err == nil else {
                        conn.cancel()
                        return
                    }
                    let hdr = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(expectedBody.count)\r\nConnection: close\r\n\r\n"
                    var pkt = Data(hdr.utf8)
                    pkt.append(expectedBody)
                    conn.send(content: pkt, isComplete: true) { _ in
                        conn.cancel()
                    }
                }
            }
            defer { listener.cancel() }

            XCTAssertGreaterThan(listener.port, 0, "\(mode.rawValue) must bind an ephemeral port > 0 without EINVAL")
            XCTAssertEqual(
                listener.backend,
                mode == .nwListenerOnly ? .nwListener : .posixBsd
            )
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(listener.port)/ping"))
            let (body, http) = try await fetchLoopback(url: url)
            XCTAssertEqual(http.statusCode, 200)
            XCTAssertEqual(body, expectedBody)
        }

        // 1C. Proxy #1: LocalHeaderProxyServer (/proxy/<id>/..., /stream/<id>/..., leaf naming & MIME sniffing)
        XCTAssertEqual(
            LocalHeaderProxyServer.proxyLeafFileName(for: try XCTUnwrap(URL(string: "https://cdn.marco.test/vod/movie.mp4"))),
            "stream.mp4"
        )
        XCTAssertEqual(
            LocalHeaderProxyServer.proxyLeafFileName(for: try XCTUnwrap(URL(string: "https://cdn.marco.test/live/index.m3u8"))),
            "master.m3u8"
        )
        XCTAssertEqual(
            LocalHeaderProxyServer.proxyLeafFileName(
                for: try XCTUnwrap(URL(string: "https://cdn.marco.test/play?id=100")),
                fileNameHint: "ep01_uhd.mp4"
            ),
            "stream.mp4"
        )
        XCTAssertEqual(
            LocalHeaderProxyServer.proxyLeafFileName(
                for: try XCTUnwrap(URL(string: "https://cdn.marco.test/play?id=101")),
                contentTypeHint: "application/vnd.apple.mpegurl"
            ),
            "master.m3u8"
        )
        XCTAssertEqual(
            LocalHeaderProxyServer.proxyLeafFileName(
                for: try XCTUnwrap(URL(string: "https://cdn.marco.test/play?id=102"))
            ),
            "stream"
        )

        let mp4FtypPayload: Data = {
            var d = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D])
            d.append(Data(repeating: 0xAB, count: 244))
            return d
        }()
        let hlsMagicPayload = Data("#EXTM3U\n#EXT-X-VERSION:3\n".utf8)
        let opaqueStreamUrl = try XCTUnwrap(URL(string: "https://cdn.marco.test/media/opaque?tok=v17"))

        XCTAssertEqual(
            LocalHeaderProxyServer.inferEffectiveMediaContentType(
                statusCode: 200,
                upstreamContentType: "application/octet-stream",
                requestLeaf: "stream",
                targetUrl: opaqueStreamUrl,
                firstChunk: mp4FtypPayload
            ),
            "video/mp4"
        )
        XCTAssertEqual(
            LocalHeaderProxyServer.inferEffectiveMediaContentType(
                statusCode: 200,
                upstreamContentType: "application/octet-stream",
                requestLeaf: "stream",
                targetUrl: opaqueStreamUrl,
                firstChunk: hlsMagicPayload
            ),
            "application/vnd.apple.mpegurl"
        )

        let headerProxy = LocalHeaderProxyServer { _, _, _ in
            ProxyUpstreamResponse(
                statusCode: 200,
                headers: ["Content-Type": "application/octet-stream", "Accept-Ranges": "bytes"],
                body: mp4FtypPayload
            )
        }
        defer { headerProxy.stop() }
        let headerReg = try await headerProxy.registerStreamWithId(
            url: opaqueStreamUrl,
            headers: ["Referer": "https://ref.marco.test/"],
            fileNameHint: "feature.mp4"
        )
        XCTAssertGreaterThan(headerProxy.port, 0)
        XCTAssertEqual(headerReg.proxyUrl.path, "/proxy/\(headerReg.sessionId)/stream.mp4")

        let (proxyPathBody, proxyPathHttp) = try await fetchLoopback(url: headerReg.proxyUrl)
        XCTAssertEqual(proxyPathHttp.statusCode, 200)
        XCTAssertEqual(proxyPathHttp.value(forHTTPHeaderField: "Content-Type"), "video/mp4")
        XCTAssertEqual(proxyPathBody, mp4FtypPayload)

        let streamAliasUrl = try XCTUnwrap(
            URL(string: "http://127.0.0.1:\(headerProxy.port)/stream/\(headerReg.sessionId)/stream.mp4")
        )
        let (streamPathBody, streamPathHttp) = try await fetchLoopback(url: streamAliasUrl)
        XCTAssertEqual(streamPathHttp.statusCode, 200)
        XCTAssertEqual(streamPathHttp.value(forHTTPHeaderField: "Content-Type"), "video/mp4")
        XCTAssertEqual(streamPathBody, mp4FtypPayload)

        // 1D. Proxy #2: OfflineHlsLease
        let offlineDir = tempRoot.appendingPathComponent("offline_hls", isDirectory: true)
        try FileManager.default.createDirectory(at: offlineDir, withIntermediateDirectories: true)
        let m3u8Content = Data("#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:4\n#EXTINF:4.0,\nseg0.ts\n#EXT-X-ENDLIST\n".utf8)
        let tsContent = Data([0x47, 0x40, 0x00, 0x10] + [UInt8](repeating: 0x55, count: 184))
        let m3u8Path = offlineDir.appendingPathComponent("index.m3u8")
        try m3u8Content.write(to: m3u8Path)
        try tsContent.write(to: offlineDir.appendingPathComponent("seg0.ts"))

        let offlineLease = try await OfflineHlsLease.open(path: m3u8Path.path)
        defer { offlineLease.close() }
        XCTAssertEqual(offlineLease.url.host, "127.0.0.1")
        XCTAssertGreaterThan(offlineLease.url.port ?? 0, 0)
        let (fetchedM3u8, m3u8Http) = try await fetchLoopback(url: offlineLease.url)
        XCTAssertEqual(m3u8Http.statusCode, 200)
        XCTAssertEqual(fetchedM3u8, m3u8Content)
        let segUrl = offlineLease.url.deletingLastPathComponent().appendingPathComponent("seg0.ts")
        let (fetchedTs, tsHttp) = try await fetchLoopback(url: segUrl)
        XCTAssertEqual(tsHttp.statusCode, 200)
        XCTAssertEqual(fetchedTs, tsContent)

        // 1E. Proxy #3: NetdiskRangeProxyServer (quark concurrency <= 2 + HTTP 400 strict degradation)
        let quarkMediaUrl = try XCTUnwrap(URL(string: "https://drive.quark.cn/file/v17_range_movie.mp4"))
        let quarkPolicy = NetdiskHeaderPolicy(
            originUrl: quarkMediaUrl,
            baseHeaders: ["Referer": "https://pan.quark.cn/"],
            cookieDomains: ["quark.cn"]
        )
        XCTAssertLessThanOrEqual(
            NetdiskRangeProxyServer.recommendedMaxWorkers(
                for: quarkMediaUrl,
                policy: quarkPolicy,
                driveKey: "quark",
                configuredWorkers: 6
            ),
            2
        )

        let rangePayload = Data((0..<4096).map { UInt8(($0 * 7) & 0xFF) })
        let range400Seen = V17LockedBox<Int>(0)
        V17MockURLProtocol.setHandler { req in
            let rangeHdr = req.value(forHTTPHeaderField: "Range") ?? ""
            if !rangeHdr.isEmpty {
                range400Seen.withLock { $0 += 1 }
                return .text("Strict Netdisk Range Bad Request", statusCode: 400)
            }
            return .data(
                rangePayload,
                statusCode: 200,
                contentType: "video/mp4",
                headers: ["Content-Length": "\(rangePayload.count)"]
            )
        }
        let rangeUpstreamCfg = URLSessionConfiguration.ephemeral
        rangeUpstreamCfg.protocolClasses = [V17MockURLProtocol.self]
        let rangeProxy = NetdiskRangeProxyServer(
            workers: 6,
            chunkSize: 1024,
            memoryLimit: 64 * 1024,
            sessionConfiguration: rangeUpstreamCfg
        )
        defer { rangeProxy.stop() }
        let rangeReg = try await rangeProxy.registerStream(
            url: quarkMediaUrl,
            policy: quarkPolicy,
            originalFileName: "v17_range_movie.mp4",
            driveKey: "quark"
        )
        let initialRangeWorkers = await rangeProxy.effectiveWorkers(forResourceId: rangeReg.resourceId)
        XCTAssertEqual(initialRangeWorkers, 2)

        let (rangeBody, rangeHttp) = try await fetchLoopback(url: rangeReg.proxyUrl)
        XCTAssertEqual(rangeHttp.statusCode, 200)
        XCTAssertEqual(rangeBody, rangePayload)
        XCTAssertGreaterThanOrEqual(range400Seen.value, 1)
        let degradedWorkers = await rangeProxy.effectiveWorkers(forResourceId: rangeReg.resourceId)
        let isDegraded = await rangeProxy.isDegradedToSingleSequential(forResourceId: rangeReg.resourceId)
        let rangeMetrics = await rangeProxy.metricsSnapshot()
        XCTAssertEqual(degradedWorkers, 1, "HTTP 400 on strict Quark netdisk must degrade to 1 sequential worker")
        XCTAssertTrue(isDegraded)
        XCTAssertGreaterThanOrEqual(rangeMetrics.singleConnectionDegradedCount, 1)
        V17MockURLProtocol.setHandler(nil)

        // 1F. Proxy #4: BlurayIsoLease
        let isoVobPayload = Data((0..<512).map { UInt8(($0 + 13) & 0xFF) })
        let isoBytes = makeMinimalVideoTsIso(payload: isoVobPayload)
        let isoLease = try await BlurayIsoLease.open(reader: DataIsoReader(data: isoBytes))
        defer { isoLease.close() }
        XCTAssertEqual(isoLease.url.host, "127.0.0.1")
        XCTAssertGreaterThan(isoLease.url.port ?? 0, 0)
        XCTAssertTrue(isoLease.playlistInfo.isDvdVob)
        let (isoBody, isoHttp) = try await fetchLoopback(url: isoLease.url)
        XCTAssertEqual(isoHttp.statusCode, 200)
        XCTAssertEqual(isoBody, isoVobPayload)
        let (isoSlice, isoRangeHttp) = try await fetchLoopback(
            url: isoLease.url,
            headers: ["Range": "bytes=32-95"]
        )
        XCTAssertEqual(isoRangeHttp.statusCode, 206)
        XCTAssertEqual(isoSlice, isoVobPayload.subdata(in: 32..<96))

        // 1G. Proxy #5: PythonLocalProxyServer
        let pyProxy = PythonLocalProxyServer()
        defer { pyProxy.stop() }
        let pyReg = try await pyProxy.register { params in
            let tag = params["siteKey"] ?? ""
            let payload: [Any] = [200, "text/plain; charset=utf-8", "v17-py-ok:\(tag.count)"]
            let encoded = try JSONSerialization.data(withJSONObject: payload)
            return String(decoding: encoded, as: UTF8.self)
        }
        XCTAssertGreaterThan(pyProxy.listeningPort, 0)
        let pyUrl = try XCTUnwrap(URL(string: pyReg.proxyBaseURL))
        let (pyBody, pyHttp) = try await fetchLoopback(url: pyUrl)
        XCTAssertEqual(pyHttp.statusCode, 200)
        XCTAssertEqual(String(decoding: pyBody, as: UTF8.self), "v17-py-ok:\(pyReg.token.count)")
        pyProxy.unregister(token: pyReg.token)

        // 1H. Proxy #6: SmbMediaStreamProxy
        let smbPayload = Data((0..<256).map { UInt8(($0 * 5 + 3) & 0xFF) })
        let mockSmbServer = try await startMockSmb2Server(filePayload: smbPayload)
        defer { mockSmbServer.cancel() }
        let smbProxy = SmbMediaStreamProxy()
        defer { smbProxy.stop() }
        let smbReg = try await smbProxy.registerFile(
            host: "127.0.0.1",
            port: mockSmbServer.port,
            share: "Movies",
            relativePath: "demo_v17.mp4"
        )
        XCTAssertGreaterThan(smbProxy.listeningPort, 0)
        XCTAssertEqual(smbReg.proxyUrl.host, "127.0.0.1")
        XCTAssertEqual(smbReg.proxyUrl.pathExtension.lowercased(), "mp4")
        let (smbBody, smbHttp) = try await fetchLoopback(url: smbReg.proxyUrl)
        XCTAssertEqual(smbHttp.statusCode, 200)
        XCTAssertEqual(smbBody, smbPayload)
        smbProxy.revokeSession(smbReg.sessionId)

        // 1I. Proxy #7: LanConfigServer
        let lanStorage = try makeTempStorage(name: "lan_server_storage")
        let lanServer = LanConfigServer(storage: lanStorage)
        defer { lanServer.stop() }
        let lanPort = try await lanServer.start(loopbackOnly: true)
        XCTAssertGreaterThan(lanPort, 0)
        let lanUrl = try XCTUnwrap(URL(string: lanServer.configureUrl(forHost: "127.0.0.1")))
        let (lanBody, lanHttp) = try await fetchLoopback(url: lanUrl)
        XCTAssertEqual(lanHttp.statusCode, 200)
        XCTAssertFalse(lanBody.isEmpty)
        lanServer.stop()
    }

    // MARK: - Test 02: Cat .js.md5 Single-Flight Import, Script Wrap & Sniffer Proxy

    func test02_CatMd5SingleFlightLongBudgetImportStandaloneScriptWrapAndPlaybackSniffProxy() async throws {
        // 2A. Long-budget constants & CatPaw bundle detection
        XCTAssertGreaterThanOrEqual(CmsClient.checksumDownloadTimeoutSeconds, 25.0)
        XCTAssertGreaterThanOrEqual(CmsClient.catpawInstallTimeoutSeconds, 30.0)
        XCTAssertTrue(CatpawSourceHost.isBundle("function catServerFactory() { return {}; }"))
        XCTAssertTrue(CatpawSourceHost.isBundle("const port = globalThis.catDartServerPort || 0;"))
        XCTAssertTrue(CatpawSourceHost.isBundle("// CatVodSpider bundle\nmodule.exports = { start() {} };"))
        XCTAssertFalse(CatpawSourceHost.isBundle(#"{"sites":[]}"#))

        // 2B. Single-flight sequential .js.md5 import: okhttp/3.15 -> 403 -> Safari UA fallback + standalone wrap
        let spiderScript = """
        export default {
            init(cfg) { return cfg; },
            home(filter) { return JSON.stringify({ class: [], list: [] }); },
            detail(id) { return JSON.stringify({ list: [] }); },
            play(flag, id) { return JSON.stringify({ url: id }); }
        };
        """
        let spiderData = Data(spiderScript.utf8)
        let spiderMd5 = Self.md5Hex(spiderData)

        let drpyRuleScript = """
        var rule = {
            title: 'V17规则测试',
            host: 'https://drpy.marco.test',
            url: '/vod/fyclass/fypage.html',
            searchUrl: '/search?wd=**',
            searchable: 2
        };
        """
        let drpyData = Data(drpyRuleScript.utf8)
        let drpyMd5 = Self.md5Hex(drpyData)

        let md5UserAgents = V17LockedBox<[String]>([])
        V17MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad Request", statusCode: 400) }
            let ua = req.value(forHTTPHeaderField: "User-Agent") ?? ""
            if url.path == "/cat/index.js.md5" {
                md5UserAgents.withLock { $0.append(ua) }
                if ua == CmsClient.tvBoxUserAgent {
                    return .text("<html>WAF Challenge</html>", statusCode: 403)
                }
                return .text(spiderMd5, statusCode: 200, contentType: "text/plain; charset=utf-8")
            }
            if url.path == "/cat/index.js" {
                return .data(spiderData, statusCode: 200, contentType: "application/javascript; charset=utf-8")
            }
            if url.path == "/drpy/rule.js.md5" {
                return .text("\(drpyMd5)  rule.js\n", statusCode: 200, contentType: "text/plain; charset=utf-8")
            }
            if url.path == "/drpy/rule.js" {
                return .data(drpyData, statusCode: 200, contentType: "application/javascript; charset=utf-8")
            }
            return .text("Not Found", statusCode: 404)
        }

        let storage = try makeTempStorage(name: "test02_storage")
        let mockSession = makeMockSession()
        defer { mockSession.invalidateAndCancel() }
        let cmsClient = CmsClient(session: mockSession)

        let (wrappedRaw, parsedSpiderCfg) = try await cmsClient.fetchConfig(
            from: "https://cat-mirror.example/cat/index.js.md5",
            defaultName: "V17脚本站",
            storage: storage
        )
        let recordedUas = md5UserAgents.value
        XCTAssertEqual(
            recordedUas.count,
            2,
            "Checksum .md5 import must be single-flight sequential (okhttp/3.15 -> Safari), never 4-UA concurrent spam"
        )
        XCTAssertEqual(recordedUas.first, CmsClient.tvBoxUserAgent)
        XCTAssertEqual(recordedUas.last, CmsClient.defaultSafariUserAgent)

        let wrappedJson = try XCTUnwrap(
            (try? JSONSerialization.jsonObject(with: Data(wrappedRaw.utf8))) as? [String: Any]
        )
        let wrappedSites = try XCTUnwrap(wrappedJson["sites"] as? [[String: Any]])
        XCTAssertEqual(wrappedSites.count, 1)
        XCTAssertEqual(wrappedSites[0]["key"] as? String, "verified_script")
        XCTAssertEqual(wrappedSites[0]["api"] as? String, "csp_LocalScript.js")
        let wrappedExt = try XCTUnwrap(wrappedSites[0]["ext"] as? [String: Any])
        XCTAssertEqual(wrappedExt["script"] as? String, spiderScript)
        XCTAssertEqual(wrappedExt["origin"] as? String, "https://cat-mirror.example/cat/index.js")
        XCTAssertEqual(parsedSpiderCfg.sites.count, 1)
        XCTAssertEqual(parsedSpiderCfg.sites[0].key, "verified_script")
        XCTAssertEqual(parsedSpiderCfg.sites[0].api, "csp_LocalScript.js")

        let (wrappedDrpyRaw, parsedDrpyCfg) = try await cmsClient.fetchConfig(
            from: "https://cat-mirror.example/drpy/rule.js.md5",
            defaultName: "V17DRPY站",
            storage: storage
        )
        XCTAssertTrue(wrappedDrpyRaw.contains("csp_LocalRule.js"))
        XCTAssertEqual(parsedDrpyCfg.sites.count, 1)
        XCTAssertEqual(parsedDrpyCfg.sites[0].key, "verified_script")
        XCTAssertEqual(parsedDrpyCfg.sites[0].api, "csp_LocalRule.js")

        // 2C. CmsParser.parseConfig preserves parses[].flags and parses[].ext
        let parsesConfigJson = """
        {
          "sites": [
            { "key": "demo_vod", "name": "示例点播", "type": 1, "api": "https://cdn.marco.test/api.php/provide/vod/" }
          ],
          "parses": [
            {
              "name": "主解析",
              "type": 1,
              "url": "https://jx.marco.test/json?url=",
              "ext": {
                "flag": ["qq", "qiyi", "youku"],
                "header": { "User-Agent": "MarcoParseUA/2.0" }
              }
            },
            {
              "name": "网页嗅探解析",
              "type": 0,
              "url": "https://jx.marco.test/web?url=",
              "flag": "qq,bilibili"
            }
          ]
        }
        """
        let parsedWithParses = try CmsParser.parseConfig(
            parsesConfigJson,
            origin: "https://cat-mirror.example/tvbox.json"
        )
        XCTAssertEqual(parsedWithParses.parses.count, 2)
        XCTAssertEqual(parsedWithParses.parses[0].flags, ["qq", "qiyi", "youku"])
        XCTAssertTrue(parsedWithParses.parses[0].ext.contains("qiyi"))
        XCTAssertEqual(parsedWithParses.parses[0].headers["User-Agent"], "MarcoParseUA/2.0")
        XCTAssertEqual(parsedWithParses.parses[1].flags, ["qq", "bilibili"])

        // 2D. Official video page detection + HeadlessMediaWebSniffer fallback + LocalHeaderProxyServer header forwarding
        XCTAssertTrue(CmsClient.isOfficialVideoPageOrHtmlWrapper("https://v.qq.com/x/cover/mzc00200v17/e001.html"))
        XCTAssertTrue(CmsClient.isOfficialVideoPageOrHtmlWrapper("https://www.bilibili.com/video/BV1V17Test99"))
        var iqiyiPageComps = URLComponents()
        iqiyiPageComps.scheme = "https"
        iqiyiPageComps.host = "www.iqiyi.com"
        iqiyiPageComps.path = "/v_19rrv17demo.html"
        let iqiyiPageUrl = try XCTUnwrap(iqiyiPageComps.string)
        XCTAssertTrue(CmsClient.isOfficialVideoPageOrHtmlWrapper(iqiyiPageUrl))
        XCTAssertTrue(CmsClient.isOfficialVideoPageOrHtmlWrapper("https://player.marco.test/embed/9988"))
        XCTAssertFalse(CmsClient.isOfficialVideoPageOrHtmlWrapper("https://cdn.marco.test/media/movie.mp4"))
        XCTAssertFalse(CmsClient.isOfficialVideoPageOrHtmlWrapper("https://cdn.marco.test/live/index.m3u8"))
        XCTAssertFalse(CmsClient.isOfficialVideoPageOrHtmlWrapper("http://127.0.0.1:18888/stream.mp4"))

        V17MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad Request", statusCode: 400) }
            if url.host == "jx.marco.test" {
                return .json(["code": 500, "msg": "parse failed"], statusCode: 500)
            }
            if url.host == "v.qq.com" {
                return .text("<html><head><title>Video</title></head><body>No direct media</body></html>")
            }
            return .text("Not Found", statusCode: 404)
        }

        let sniffedTargets = V17LockedBox<[String]>([])
        let sniffedMediaUrl = "https://media-edge.marco.test/play/stream_token?id=42"
        let sniffedHeaders: [String: String] = [
            "Referer": "https://jx.marco.test/",
            "Origin": "https://jx.marco.test",
            "User-Agent": "MarcoSniffUA/1.0",
            "Cookie": "edge_sid=v17tok",
        ]
        cmsClient.setWebSniffer { targetUrl, _, _, _, _ in
            sniffedTargets.withLock { $0.append(targetUrl) }
            return (url: sniffedMediaUrl, headers: sniffedHeaders)
        }
        defer { cmsClient.setWebSniffer(nil) }

        let sniffedMp4Body: Data = {
            var d = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6D, 0x70, 0x34, 0x32])
            d.append(Data(repeating: 0xCD, count: 300))
            return d
        }()
        let receivedUpstreamHeaders = V17LockedBox<[String: String]>([:])
        let sniffProxy = LocalHeaderProxyServer { _, _, headers in
            receivedUpstreamHeaders.withLock { $0 = headers }
            return ProxyUpstreamResponse(
                statusCode: 200,
                headers: ["Content-Type": "application/octet-stream"],
                body: sniffedMp4Body
            )
        }
        defer { sniffProxy.stop() }

        let vodSite = CmsSite(
            key: "v17_vod",
            name: "V17点播",
            type: 1,
            api: "https://cdn.marco.test/api.php/provide/vod/"
        )
        let officialEpisode = CmsEpisode(
            name: "第1集",
            url: "https://v.qq.com/x/cover/mzc00200v17/e001.html",
            originalFileName: "ep01_sniffed.mp4"
        )
        let resolvedPlay = try await cmsClient.resolvePlayableStream(
            site: vodSite,
            lineName: "qq",
            episode: officialEpisode,
            parses: parsedWithParses.parses,
            storage: storage,
            headerProxy: sniffProxy
        )
        XCTAssertFalse(sniffedTargets.value.isEmpty, "Headless web sniffer callback must fire when JSON parses fail")
        XCTAssertTrue(
            sniffedTargets.value.first?.hasPrefix("https://jx.marco.test/web?url=") == true,
            "Flag-matched web parse should be tried first for official video page"
        )
        XCTAssertTrue(resolvedPlay.isProxied)
        XCTAssertEqual(resolvedPlay.playableUrl.host, "127.0.0.1")
        XCTAssertTrue(
            resolvedPlay.playableUrl.lastPathComponent.hasSuffix(".mp4"),
            "Proxied sniffed URL must preserve container suffix (.mp4), got \(resolvedPlay.playableUrl.absoluteString)"
        )

        let (proxiedSniffBody, proxiedSniffHttp) = try await fetchLoopback(url: resolvedPlay.playableUrl)
        XCTAssertEqual(proxiedSniffHttp.statusCode, 200)
        XCTAssertEqual(proxiedSniffHttp.value(forHTTPHeaderField: "Content-Type"), "video/mp4")
        XCTAssertEqual(proxiedSniffBody, sniffedMp4Body)

        let forwarded = receivedUpstreamHeaders.value
        let lowerMap = Dictionary(uniqueKeysWithValues: forwarded.map { ($0.key.lowercased(), $0.value) })
        XCTAssertEqual(lowerMap["referer"], "https://jx.marco.test/")
        XCTAssertEqual(lowerMap["origin"], "https://jx.marco.test")
        XCTAssertEqual(lowerMap["user-agent"], "MarcoSniffUA/1.0")
        XCTAssertEqual(lowerMap["cookie"], "edge_sid=v17tok")

        // 2E. CatpawSourceHost.resolveLocalProxyUrlSync rewrites catpaw:// and relative /proxy?... URLs
        let bundleHash = String(repeating: "a", count: 64)
        let secret = String(repeating: "b", count: 64)
        let activeBase = try XCTUnwrap(URL(string: "http://127.0.0.1:19876/\(secret)"))
        let rewrittenCatpaw = CatpawSourceHost.resolveLocalProxyUrlSync(
            "catpaw://\(bundleHash)/proxy?site=demo&url=enc123",
            activeBaseUrl: activeBase
        )
        XCTAssertEqual(
            rewrittenCatpaw,
            "http://127.0.0.1:19876/\(secret)/\(bundleHash)/proxy?site=demo&url=enc123"
        )
        let rewrittenRelative = CatpawSourceHost.resolveLocalProxyUrlSync(
            "/proxy?site=demo&url=enc123",
            activeBaseUrl: activeBase,
            defaultBundleHash: bundleHash
        )
        XCTAssertEqual(
            rewrittenRelative,
            "http://127.0.0.1:19876/\(secret)/\(bundleHash)/proxy?site=demo&url=enc123"
        )
    }

    // MARK: - Test 03: Quark RFC3986 Stoken, Anon-First HTTP 400 H5 Failover, Single-Flight & Silent Prewarmer

    func test03_QuarkRfc3986StokenEncodingAnonymousFirstHttp400H5FailoverSingleFlightAndSilentPrewarmer() async throws {
        // 3A. RFC 3986 query encoding for Base64 stoken (`+`, `/`, `=`, `&`)
        let rawStoken = "ab+cd/ef=gh&ij"
        let encodedStoken = QuarkDriveClient.rfc3986EncodeQueryComponent(rawStoken)
        XCTAssertEqual(encodedStoken, "ab%2Bcd%2Fef%3Dgh%26ij")
        XCTAssertFalse(encodedStoken.contains("+"))
        XCTAssertFalse(encodedStoken.contains("/"))
        XCTAssertFalse(encodedStoken.contains("="))
        XCTAssertFalse(encodedStoken.contains("&"))

        let builtQuery = QuarkDriveClient.buildRfc3986EncodedQuery([
            ("pwd_id", "qkv17pwd"),
            ("stoken", rawStoken),
        ])
        XCTAssertEqual(builtQuery, "pwd_id=qkv17pwd&stoken=ab%2Bcd%2Fef%3Dgh%26ij")

        // 3B. CloudShareClient RFC 3986 query encoding (UC share listing with Base64 stoken)
        let ucObservedDetailQuery = V17LockedBox<String>("")
        V17MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad", statusCode: 400) }
            if url.path.hasSuffix("/share/sharepage/token") {
                return .json(["status": 200, "code": 0, "data": ["stoken": rawStoken]])
            }
            if url.path.hasSuffix("/share/sharepage/detail") {
                ucObservedDetailQuery.withLock { $0 = url.query ?? "" }
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "share": ["title": "UC测试合集", "status": 1],
                        "list": [[
                            "fid": "uc_fid_01",
                            "file_name": "Episode01+4K.mp4",
                            "size": 1_048_576,
                            "category": 1,
                            "dir": false,
                            "share_fid_token": "uc+tok/1=",
                        ]],
                    ],
                    "metadata": ["_total": 1],
                ])
            }
            return .text("Not Found", statusCode: 404)
        }
        let ucSession = makeMockSession()
        defer { ucSession.invalidateAndCancel() }
        let cloudClient = CloudShareClient(session: ucSession, ucApiBaseUrl: "https://uc-api.marco.test")
        let ucListing = try await cloudClient.listShare(rawUrl: "https://drive.uc.cn/s/ucv17share")
        XCTAssertEqual(ucListing.files.count, 1)
        XCTAssertTrue(
            ucObservedDetailQuery.value.contains("stoken=ab%2Bcd%2Fef%3Dgh%26ij"),
            "CloudShareClient must RFC3986-encode stoken query parameter, got: \(ucObservedDetailQuery.value)"
        )
        XCTAssertTrue(
            ucListing.files[0].playUrl.contains("Episode01%2B4K.mp4"),
            "CloudShareClient mmcloud URI must RFC3986-encode '+' in filename"
        )

        // 3C. QuarkDriveClient: anonymous-first + HTTP 400 -> drive-h.quark.cn (fr=h5 + iPhone UA) + 3-way Single-Flight save coalescing
        let tokenRequests = V17LockedBox<[(host: String, query: String, cookie: String?, ua: String)]>([])
        let detailRequests = V17LockedBox<[(host: String, query: String, cookie: String?, ua: String)]>([])
        let saveCallCount = V17LockedBox<Int>(0)
        let resolvedDirectMediaUrl = "https://cdn.marco.test/quark/Demo.2160p.DV.mp4"

        V17MockURLProtocol.setHandler { req in
            guard let url = req.url else { return .text("Bad", statusCode: 400) }
            let host = (url.host ?? "").lowercased()
            let query = url.query ?? ""
            let cookie = req.value(forHTTPHeaderField: "Cookie")
            let ua = req.value(forHTTPHeaderField: "User-Agent") ?? ""

            if url.path == "/1/clouddrive/member" {
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": ["member_type": "SVIP", "total_capacity": 10_000_000_000],
                ])
            }
            if url.path == "/1/clouddrive/share/sharepage/token" {
                tokenRequests.withLock { $0.append((host, query, cookie, ua)) }
                if host == "drive-pc.quark.cn" {
                    return .json(["status": 400, "code": 400, "message": "bad request"], statusCode: 400)
                }
                if host == "drive-h.quark.cn" {
                    return .json(["status": 200, "code": 0, "data": ["stoken": rawStoken]])
                }
            }
            if url.path == "/1/clouddrive/share/sharepage/detail" {
                detailRequests.withLock { $0.append((host, query, cookie, ua)) }
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "share": ["title": "夸克V17测试", "status": 1],
                        "list": [[
                            "fid": "qkv17fid001",
                            "file_name": "Demo.2160p.DV.mp4",
                            "size": 52_428_800,
                            "category": 1,
                            "dir": false,
                            "share_fid_token": "qkv17sharetok01",
                        ]],
                    ],
                    "metadata": ["_total": 1],
                ])
            }
            if url.path == "/1/clouddrive/file/sort" {
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [
                        "list": [[
                            "fid": "qkv17tempdir",
                            "file_name": "0000temp",
                            "dir": true,
                            "file_type": 0,
                        ]],
                    ],
                ])
            }
            if url.path == "/1/clouddrive/share/sharepage/save" {
                saveCallCount.withLock { $0 += 1 }
                return .json(
                    [
                        "status": 200,
                        "code": 0,
                        "data": [
                            "save_as": ["save_as_top_fids": ["qkv17ownedfid01"]],
                        ],
                    ],
                    delaySeconds: 0.08
                )
            }
            if url.path == "/1/clouddrive/file/download" {
                return .json([
                    "status": 200,
                    "code": 0,
                    "data": [[
                        "fid": "qkv17ownedfid01",
                        "download_url": resolvedDirectMediaUrl,
                    ]],
                ])
            }
            if url.path == "/1/clouddrive/file/v2/play" {
                return .json(["status": 200, "code": 0, "data": ["video_list": []]])
            }
            return .text("Not Found", statusCode: 404)
        }

        let quarkSession = makeMockSession()
        defer { quarkSession.invalidateAndCancel() }
        let quarkClient = QuarkDriveClient(session: quarkSession)
        let validCookie = "__pus=qk981273645abcde; __puus=qk546372819fghij"
        let shareUrl = "https://pan.quark.cn/s/qkv17share001"

        // Launch 3 concurrent resolvePlayback calls for the identical (shareUrl, fid)
        let concurrentResults: [ResolvedPlayback] = try await withThrowingTaskGroup(of: ResolvedPlayback.self) { group in
            for _ in 0..<3 {
                group.addTask {
                    try await quarkClient.resolvePlayback(
                        shareUrl: shareUrl,
                        fid: "qkv17fid001",
                        cookie: validCookie
                    )
                }
            }
            var out: [ResolvedPlayback] = []
            for try await item in group {
                out.append(item)
            }
            return out
        }

        XCTAssertEqual(concurrentResults.count, 3)
        for res in concurrentResults {
            XCTAssertEqual(res.playableUrl.absoluteString, resolvedDirectMediaUrl)
        }
        XCTAssertEqual(
            saveCallCount.value,
            1,
            "3 concurrent resolvePlayback calls for same (shareUrl, fid) must coalesce into exactly 1 /sharepage/save"
        )

        let tokReqs = tokenRequests.value
        XCTAssertEqual(tokReqs.count, 2, "Should try drive-pc.quark.cn once then failover to drive-h.quark.cn")
        XCTAssertEqual(tokReqs[0].host, "drive-pc.quark.cn")
        XCTAssertNil(tokReqs[0].cookie, "Public share /sharepage/token must be anonymous-first (no Cookie)")
        XCTAssertEqual(tokReqs[1].host, "drive-h.quark.cn")
        XCTAssertTrue(tokReqs[1].query.contains("fr=h5"), "H5 failover must pass fr=h5")
        XCTAssertTrue(tokReqs[1].ua.contains("iPhone"), "H5 failover must use mobile Safari iPhone UA")
        XCTAssertNil(tokReqs[1].cookie, "H5 failover retry must not send stale Cookie")

        let detReqs = detailRequests.value
        XCTAssertEqual(detReqs.count, 1)
        XCTAssertEqual(detReqs[0].host, "drive-h.quark.cn")
        XCTAssertTrue(detReqs[0].query.contains("fr=h5"))
        XCTAssertTrue(detReqs[0].query.contains("stoken=ab%2Bcd%2Fef%3Dgh%26ij"))
        XCTAssertNil(detReqs[0].cookie)

        // 3D. Verify stale cookie stripping on non-anonymous-first listShare HTTP 400 failover
        tokenRequests.withLock { $0.removeAll() }
        let staleListResult = try await quarkClient.listShare(
            shareUrl: shareUrl,
            cookieProvider: { _ in validCookie },
            anonymousFirst: false
        )
        XCTAssertEqual(staleListResult.files.count, 1)
        let staleTokReqs = tokenRequests.value
        XCTAssertEqual(staleTokReqs.count, 2)
        XCTAssertEqual(staleTokReqs[0].host, "drive-pc.quark.cn")
        XCTAssertNotNil(staleTokReqs[0].cookie)
        XCTAssertEqual(staleTokReqs[1].host, "drive-h.quark.cn")
        XCTAssertNil(staleTokReqs[1].cookie, "HTTP 400 recovery must strip stale Cookie on retry")
        XCTAssertTrue(staleTokReqs[1].query.contains("fr=h5"))
        XCTAssertTrue(staleTokReqs[1].ua.contains("iPhone"))

        // 3E. PlaybackStreamPrewarmer:
        // (1) Netdisk transfer streams (`mmquark://...`) must be blocked from speculative prewarming (0 network, 0 failures)
        // (2) Non-netdisk failing background prewarm resolves cleanly, leaves 0 cached entries, increments swallowedFailureCount
        let prewarmer = PlaybackStreamPrewarmer()
        defer { prewarmer.invalidateAll() }
        XCTAssertEqual(prewarmer.swallowedFailureCount(), 0)

        let emptyStorage = try makeTempStorage(name: "prewarmer_empty_storage")
        let prewarmCms = CmsClient(session: quarkSession)
        let quarkPrewarmSite = CmsSite(
            key: "v17_prewarm_site",
            name: "预热测试站",
            type: 1,
            api: "https://cdn.marco.test/api.php/provide/vod/"
        )
        let netdiskEpisode = CmsEpisode(
            name: "未登录夸克源",
            url: "mmquark://play?pwd_id=qkv17share001&fid=qkv17fid001"
        )
        let netdiskLine = CmsLine(id: "line_quark", name: "夸克网盘", episodes: [netdiskEpisode])
        XCTAssertTrue(
            PlaybackStreamPrewarmer.isNetdiskTransferStream(url: netdiskEpisode.url, lineName: netdiskLine.name),
            "Netdisk transfer stream must be flagged to avoid speculative prewarming"
        )
        prewarmer.prewarm(
            site: quarkPrewarmSite,
            line: netdiskLine,
            episode: netdiskEpisode,
            cmsClient: prewarmCms,
            storage: emptyStorage
        )
        let skippedNetdisk = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: quarkPrewarmSite.key,
            lineId: netdiskLine.id,
            episodeUrl: netdiskEpisode.url,
            timeoutSeconds: 1.0
        )
        XCTAssertNil(skippedNetdisk)
        XCTAssertEqual(prewarmer.cachedEntryCount(), 0)
        XCTAssertEqual(prewarmer.swallowedFailureCount(), 0, "Blocked netdisk prewarm must not invoke resolver or record failure")

        let failingDirectSite = CmsSite(
            key: "v17_prewarm_t4_fail",
            name: "直链预热失败测试站",
            type: 4,
            api: "https://cdn.marco.test/t4/v17_prewarm_broken"
        )
        let failingDirectEpisode = CmsEpisode(
            name: "失效直链测试",
            url: "v17_broken_direct_ep_id"
        )
        let failingDirectLine = CmsLine(id: "line_direct", name: "极速直链", episodes: [failingDirectEpisode])
        XCTAssertFalse(
            PlaybackStreamPrewarmer.isNetdiskTransferStream(url: failingDirectEpisode.url, lineName: failingDirectLine.name)
        )
        prewarmer.prewarm(
            site: failingDirectSite,
            line: failingDirectLine,
            episode: failingDirectEpisode,
            cmsClient: prewarmCms,
            storage: emptyStorage
        )
        let prewarmed = await prewarmer.takeOrAwaitPrewarmed(
            siteKey: failingDirectSite.key,
            lineId: failingDirectLine.id,
            episodeUrl: failingDirectEpisode.url,
            timeoutSeconds: 2.0
        )
        XCTAssertNil(prewarmed, "Failing background prewarm must swallow error and resolve to nil")
        XCTAssertEqual(prewarmer.cachedEntryCount(), 0, "Failing prewarm must leave zero poisoned cache entries")
        XCTAssertEqual(prewarmer.swallowedFailureCount(), 1)
        XCTAssertNotNil(prewarmer.lastSwallowedFailureDescription())
    }

    // MARK: - Test 04: Dolby Vision AVPlayer Routing & 16-Bit Unclamped Profile 5 Color Math

    func test04_DolbyVisionAvPlayerRoutingAnd16BitUnclampedProfile5ColorMath() {
        let hw = DeviceHardwareProfile(
            physicalMemoryBytes: 8 * 1024 * 1024 * 1024,
            maxPotentialEdrHeadroom: 3.0,
            thermalState: .nominal,
            isLowPowerModeEnabled: false
        )

        // 4A. Apple-native containers (.mp4/.m4v/.mov/.m3u8 & local range-proxy MP4) with DV P5/P8/P8.1/P8.4 & DDP/EAC3/DD+/Atmos -> Tier 1 AVPlayer
        let localRangeProxyDv = StreamFeatureProfile(
            url: "http://127.0.0.1:18888/tok/res/2160p.WEB-DL.H265.DV.DDP5.1.Atmos.mp4",
            episodeName: "2160p.WEB-DL.H265.DV.DDP5.1.Atmos.mp4",
            lineName: "夸克网盘",
            videoRemarks: "4K Dolby Vision Profile 8.1 DDP5.1 Atmos"
        )
        let localProxyDecision = StreamQualityAutoRouter.route(
            stream: localRangeProxyDv,
            hardware: hw,
            mpvAvailable: true
        )
        XCTAssertEqual(localProxyDecision.tier, .avPlayerHardware)
        XCTAssertEqual(localProxyDecision.engineMode, .avplayer)

        let appleNativeContainers = ["mp4", "m4v", "mov", "m3u8"]
        let dvAndAudioVariants = [
            "2160p DV DDP5.1 Atmos",
            "Dolby Vision P5 E-AC-3",
            "Dolby Vision P8 DD+ Atmos",
            "2160p Profile 8 DDP5.1",
            "2160p DV P8.1 Atmos",
            "2160p DV P8.4 E-AC-3",
        ]
        for ext in appleNativeContainers {
            for label in dvAndAudioVariants {
                let stream = StreamFeatureProfile(
                    url: "https://cdn.marco.test/uhd/movie.\(ext)",
                    episodeName: label,
                    videoRemarks: label
                )
                let decision = StreamQualityAutoRouter.route(
                    stream: stream,
                    hardware: hw,
                    mpvAvailable: true
                )
                XCTAssertEqual(
                    decision.tier,
                    .avPlayerHardware,
                    ".\(ext) with '\(label)' must lock to Tier 1 .avPlayerHardware"
                )
                XCTAssertEqual(decision.engineMode, .avplayer)
            }
        }

        // Anti-hotlink headers on Apple-native DV .mp4 -> Tier 2 .avPlayerProxyWash (still AVPlayer!)
        let hotlinkDvDecision = StreamQualityAutoRouter.route(
            stream: StreamFeatureProfile(
                url: "https://cdn.marco.test/uhd/2160p.DV.P8.1.DDP5.1.Atmos.mp4",
                episodeName: "2160p Dolby Vision Profile 8 DDP5.1 Atmos"
            ),
            headers: ["Referer": "https://ref.marco.test/"],
            hardware: hw,
            mpvAvailable: true
        )
        XCTAssertEqual(hotlinkDvDecision.tier, .avPlayerProxyWash)
        XCTAssertEqual(hotlinkDvDecision.engineMode, .avplayer)

        // 4B. TrueHD / MLP / DTS in .mp4 AND .mkv / .iso DV -> Tier 3 .mpvMetalHardware with hwdec-image-format == "auto"
        let mpvRequiredStreams: [StreamFeatureProfile] = [
            StreamFeatureProfile(url: "https://cdn.marco.test/uhd/movie.mp4", episodeName: "2160p DV TrueHD 7.1 Atmos"),
            StreamFeatureProfile(url: "https://cdn.marco.test/uhd/movie.mp4", episodeName: "2160p DV MLP 7.1"),
            StreamFeatureProfile(url: "https://cdn.marco.test/uhd/movie.mp4", episodeName: "2160p DV DTS-HD MA"),
            StreamFeatureProfile(url: "https://cdn.marco.test/uhd/movie.mkv", episodeName: "2160p Dolby Vision P5 DDP5.1", containerHint: "mkv"),
            StreamFeatureProfile(url: "https://cdn.marco.test/uhd/disc.iso", episodeName: "Blu-ray DV Profile 7", containerHint: "iso"),
        ]
        for mpvStream in mpvRequiredStreams {
            let decision = StreamQualityAutoRouter.route(
                stream: mpvStream,
                hardware: hw,
                mpvAvailable: true
            )
            XCTAssertEqual(
                decision.tier,
                .mpvMetalHardware,
                "\(mpvStream.url) (\(mpvStream.episodeName)) must route to Tier 3 .mpvMetalHardware"
            )
            XCTAssertEqual(
                decision.mpvProperties["hwdec-image-format"],
                "auto",
                "10-bit/16-bit DV/HDR Metal pipeline must use hwdec-image-format=auto, NEVER nv12"
            )
            XCTAssertNotEqual(decision.mpvProperties["hwdec-image-format"], "nv12")
            XCTAssertEqual(decision.adaptivePlan.mpvHwdecImageFormat, "auto")
        }

        // 4C. DolbyVisionProfile5ColorMath 16-bit unclamped .linear recovery preserves < 0.0 and > 1.0 components
        let negChromaIpt = DolbyVisionProfile5ColorMath.IPT(i: 0.20, ct: -0.25, cp: 0.25)
        let encodedWithNegative = DolbyVisionProfile5ColorMath.encodeBt2020RgbFromIpt(negChromaIpt)
        XCTAssertLessThan(encodedWithNegative.b, 0.0, "High negative Ct at low I produces unclamped negative B < 0.0")
        let recoveredFromNegative = DolbyVisionProfile5ColorMath.recoverIptFromBt2020Rgb(
            encodedWithNegative,
            colorLevels: .full,
            gammaMode: .linear
        )
        XCTAssertEqual(recoveredFromNegative.i, negChromaIpt.i, accuracy: 1e-6)
        XCTAssertEqual(recoveredFromNegative.ct, negChromaIpt.ct, accuracy: 1e-6)
        XCTAssertEqual(recoveredFromNegative.cp, negChromaIpt.cp, accuracy: 1e-6)

        let superHighlightIpt = DolbyVisionProfile5ColorMath.IPT(i: 0.78, ct: 0.25, cp: 0.28)
        let encodedSuperOne = DolbyVisionProfile5ColorMath.encodeBt2020RgbFromIpt(superHighlightIpt)
        XCTAssertGreaterThan(encodedSuperOne.r, 1.0, "High positive Cp at high I produces unclamped R > 1.0")
        XCTAssertGreaterThan(encodedSuperOne.b, 1.0, "High positive Ct at high I produces unclamped B > 1.0")
        let recoveredFromSuperOne = DolbyVisionProfile5ColorMath.recoverIptFromBt2020Rgb(
            encodedSuperOne,
            colorLevels: .full,
            gammaMode: .linear
        )
        XCTAssertEqual(recoveredFromSuperOne.i, superHighlightIpt.i, accuracy: 1e-6)
        XCTAssertEqual(recoveredFromSuperOne.ct, superHighlightIpt.ct, accuracy: 1e-6)
        XCTAssertEqual(recoveredFromSuperOne.cp, superHighlightIpt.cp, accuracy: 1e-6)

        // 4D. Roundtrip IPT-PQ-C2 -> LMS' -> PQ EOTF -> linear Display P3 (D65 gray, warm skin, natural sky blue)
        for level in [0.25, 0.50, 0.72] {
            let grayIpt = DolbyVisionProfile5ColorMath.IPT(i: level, ct: 0.0, cp: 0.0)
            let linearGrayP3 = DolbyVisionProfile5ColorMath.linearLmsToRgb(
                DolbyVisionProfile5ColorMath.lmsPqToLinearLms(
                    DolbyVisionProfile5ColorMath.iptPqC2ToLmsPq(grayIpt)
                ),
                outputGamut: .displayP3,
                scaleToReferenceWhite: true
            )
            XCTAssertEqual(linearGrayP3.r, linearGrayP3.g, accuracy: 1e-3)
            XCTAssertEqual(linearGrayP3.g, linearGrayP3.b, accuracy: 1e-3)
        }

        let skinIpt = DolbyVisionProfile5ColorMath.IPT(i: 0.4454, ct: 0.0645, cp: 0.0779)
        let linearSkinP3 = DolbyVisionProfile5ColorMath.linearLmsToRgb(
            DolbyVisionProfile5ColorMath.lmsPqToLinearLms(
                DolbyVisionProfile5ColorMath.iptPqC2ToLmsPq(skinIpt)
            ),
            outputGamut: .displayP3,
            scaleToReferenceWhite: true
        )
        XCTAssertGreaterThan(linearSkinP3.r, linearSkinP3.g, "Linear Display P3 skin tone must be warm (R > G)")
        XCTAssertGreaterThan(linearSkinP3.g, linearSkinP3.b, "Linear Display P3 skin tone must not shift blue/green (G > B)")

        let skyIpt = DolbyVisionProfile5ColorMath.IPT(i: 0.3427, ct: -0.1669, cp: -0.2718)
        let linearSkyP3 = DolbyVisionProfile5ColorMath.linearLmsToRgb(
            DolbyVisionProfile5ColorMath.lmsPqToLinearLms(
                DolbyVisionProfile5ColorMath.iptPqC2ToLmsPq(skyIpt)
            ),
            outputGamut: .displayP3,
            scaleToReferenceWhite: true
        )
        XCTAssertGreaterThan(linearSkyP3.b, linearSkyP3.g, "Linear Display P3 sky must be natural blue (B > G)")
        XCTAssertGreaterThan(linearSkyP3.b, linearSkyP3.r, "Linear Display P3 sky must be natural blue (B > R)")
    }

    // MARK: - Test 05: iPad Status Bar Clearance, Responsive Cards & Zero Vertical Side Dock

    func test05_PadStatusBarClearanceResponsiveCardsAndNativeUiKitZeroSideDock() {
        // 5A. Status bar clearance & top capsule minY even when physicalSafeAreaTop == 0
        let zeroSafeClearance = DuoPostureLayoutMath.padStatusBarClearance(
            physicalSafeAreaTop: 0.0,
            statusBarFrameHeight: 0.0,
            isStatusBarHidden: false
        )
        XCTAssertGreaterThanOrEqual(zeroSafeClearance, 24.0)
        XCTAssertGreaterThanOrEqual(
            DuoPostureLayoutMath.padTopCapsuleMinY(statusBarClearance: zeroSafeClearance),
            32.0
        )

        let tallBarClearance = DuoPostureLayoutMath.padStatusBarClearance(
            physicalSafeAreaTop: 20.0,
            statusBarFrameHeight: 28.0,
            isStatusBarHidden: false
        )
        XCTAssertEqual(tallBarClearance, 28.0, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(
            DuoPostureLayoutMath.padTopCapsuleMinY(statusBarClearance: tallBarClearance),
            36.0
        )

        // 5B. Home header single-row vs two-row layout
        for wideWidth in [1180.0, 1024.0, 980.0] {
            let layout = DuoPostureLayoutMath.homeHeaderLayout(
                isPad: true,
                effectiveWidth: wideWidth,
                statusBarClearance: zeroSafeClearance
            )
            XCTAssertTrue(layout.isSingleRow, "Width \(wideWidth)pt non-colliding iPad must use single-row header")
            XCTAssertGreaterThanOrEqual(layout.topFromPhysicalEdge, zeroSafeClearance + 10.0)
            XCTAssertGreaterThanOrEqual(layout.topFromPhysicalEdge, 34.0)
        }
        for portraitWidth in [834.0, 820.0, 768.0, 744.0, 720.0] {
            let layout = DuoPostureLayoutMath.homeHeaderLayout(
                isPad: true,
                effectiveWidth: portraitWidth,
                statusBarClearance: zeroSafeClearance
            )
            XCTAssertTrue(layout.isSingleRow, "Portrait iPad width \(portraitWidth)pt must keep Logo, Dock, and Right Pills level on one top row")
            XCTAssertGreaterThanOrEqual(layout.topFromPhysicalEdge, zeroSafeClearance + 10.0)
            XCTAssertLessThanOrEqual(layout.topFromPhysicalEdge, zeroSafeClearance + 16.0)
        }
        for narrowSplitWidth in [640.0, 540.0, 420.0] {
            let layout = DuoPostureLayoutMath.homeHeaderLayout(
                isPad: true,
                effectiveWidth: narrowSplitWidth,
                statusBarClearance: zeroSafeClearance
            )
            XCTAssertFalse(layout.isSingleRow, "Narrow Split View width \(narrowSplitWidth)pt must drop cleanly onto row 2")
            XCTAssertGreaterThanOrEqual(layout.topFromPhysicalEdge, zeroSafeClearance + 58.0)
            XCTAssertGreaterThanOrEqual(layout.topFromPhysicalEdge, 82.0)
        }

        // 5C. Curated topic bento columns
        XCTAssertEqual(DuoPostureLayoutMath.curatedTopicBentoColumns(usableWidth: 1120.0), 4)
        XCTAssertEqual(DuoPostureLayoutMath.curatedTopicBentoColumns(usableWidth: 960.0), 4)
        XCTAssertEqual(DuoPostureLayoutMath.curatedTopicBentoColumns(usableWidth: 834.0), 3)
        XCTAssertEqual(DuoPostureLayoutMath.curatedTopicBentoColumns(usableWidth: 680.0), 3)
        XCTAssertEqual(DuoPostureLayoutMath.curatedTopicBentoColumns(usableWidth: 500.0), 2)

        // 5D. Continue Watching responsive card width
        let portraitCardW = DuoPostureLayoutMath.continueWatchingCardWidth(usableWidth: 786.0, isLandscape: false)
        XCTAssertGreaterThanOrEqual(portraitCardW, 220.0)
        XCTAssertLessThanOrEqual(portraitCardW, 260.0)
        let landscapeCardW = DuoPostureLayoutMath.continueWatchingCardWidth(usableWidth: 1120.0, isLandscape: true)
        XCTAssertGreaterThanOrEqual(landscapeCardW, 236.0)
        XCTAssertLessThanOrEqual(landscapeCardW, 276.0)

        // 5E. Posture matrix: V22 6-posture iPhone Duo (outer portrait/landscape + inner landscape + book use vertical dock;
        //     inner portrait + tabletop use bottom floating dock; iPad uses top glass capsule)
        let postureSamples: [(expected: MarcoDevicePosture, metrics: DuoPostureMetrics, expectVerticalDock: Bool, expectBottomDock: Bool, expectTopCapsule: Bool)] = [
            (
                .compactPhone,
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 393, boundsHeight: 852,
                    isPadIdiom: false, horizontalRegular: false, verticalCompact: false,
                    safeAreaTop: 59, safeAreaBottom: 34
                ),
                false, true, false
            ),
            (
                .duoOuterCompact,
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 482, boundsHeight: 678,
                    isPadIdiom: false, horizontalRegular: false, verticalCompact: false,
                    safeAreaTop: 0, safeAreaBottom: 20, safeAreaRight: 84,
                    detectedVerticalBarEdge: .trailing
                ),
                true, false, false
            ),
            (
                .duoOuterLandscape,
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 678, boundsHeight: 482,
                    isPadIdiom: false, horizontalRegular: false, verticalCompact: true,
                    safeAreaTop: 0, safeAreaBottom: 20, safeAreaRight: 84,
                    detectedVerticalBarEdge: .trailing
                ),
                true, false, false
            ),
            (
                .duoInnerLandscape,
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 950, boundsHeight: 678,
                    isPadIdiom: false, horizontalRegular: true, verticalCompact: false,
                    safeAreaTop: 0, safeAreaBottom: 20, safeAreaRight: 84
                ),
                true, false, false
            ),
            (
                .duoInnerPortrait,
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 678, boundsHeight: 950,
                    isPadIdiom: false, horizontalRegular: true, verticalCompact: false,
                    safeAreaTop: 0, safeAreaBottom: 20
                ),
                false, true, false
            ),
            (
                .duoPartiallyFolded,
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 951, boundsHeight: 678,
                    isPadIdiom: false, horizontalRegular: true, verticalCompact: false,
                    safeAreaTop: 0, safeAreaBottom: 20, safeAreaRight: 84,
                    simulatedOverride: .duoBookFolded
                ),
                true, false, false
            ),
            (
                .duoPartiallyFolded,
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 678, boundsHeight: 950,
                    isPadIdiom: false, horizontalRegular: true, verticalCompact: false,
                    safeAreaTop: 24, safeAreaBottom: 20,
                    simulatedOverride: .duoTabletop
                ),
                false, true, false
            ),
            (
                .padPortrait,
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 834, boundsHeight: 1194,
                    isPadIdiom: true, horizontalRegular: true, verticalCompact: false,
                    safeAreaTop: 0, safeAreaBottom: 20
                ),
                false, false, true
            ),
            (
                .padLandscape,
                DuoPostureLayoutMath.resolvePosture(
                    boundsWidth: 1194, boundsHeight: 834,
                    isPadIdiom: true, horizontalRegular: true, verticalCompact: false,
                    safeAreaTop: 0, safeAreaBottom: 20
                ),
                false, false, true
            ),
        ]

        for sample in postureSamples {
            let m = sample.metrics
            XCTAssertEqual(m.posture, sample.expected)
            XCTAssertEqual(m.usesVerticalSideDock, sample.expectVerticalDock, "Mismatch usesVerticalSideDock on posture \(m.posture)")
            if sample.expectVerticalDock {
                XCTAssertEqual(m.verticalBarEdge, .trailing)
                let expectedDockW = m.verticalSideDockCompactMode
                    ? DuoPostureLayoutMath.compactOuterLandscapeVerticalDockWidth
                    : DuoPostureLayoutMath.defaultVerticalDockWidth
                XCTAssertEqual(m.verticalSideDockRect.width, expectedDockW, accuracy: 1e-6)
                XCTAssertEqual(m.contentRightInsetForVerticalDock, 100.0, accuracy: 1e-6)
            } else {
                XCTAssertEqual(m.verticalBarEdge, .none, "verticalBarEdge must be .none on posture \(m.posture)")
                XCTAssertEqual(m.contentRightInsetForVerticalDock, 0.0, accuracy: 1e-6)
                XCTAssertEqual(m.verticalSideDockRect, .zero)
            }
            XCTAssertEqual(m.usesBottomFloatingDock, sample.expectBottomDock, "Mismatch usesBottomFloatingDock on \(m.posture)")
            XCTAssertEqual(m.usesTopGlassCapsuleNav, sample.expectTopCapsule, "Mismatch usesTopGlassCapsuleNav on \(m.posture)")
            if m.isPad {
                XCTAssertGreaterThanOrEqual(m.topNavAnchorRect.minY, 32.0, "iPad top capsule minY must clear status bar even when safeAreaTop==0")
            }
        }
    }

    // MARK: - Test 06: ClearLogo 100% OCR, Festival Blacklist, Domestic Channels, Motion-Comic Isolation & Zero-Hallucination Episodes

    func test06_ClearLogoOcrFestivalBlacklistDomesticChannelsMotionComicIsolationAndZeroHallucinationEpisodes() async throws {
        // 6A. Timeout constant & bidirectional motion-comic cache/artwork isolation
        XCTAssertEqual(TmdbNetworkCoordinator.noVpnDirectProbeTimeoutSeconds, 3.2, accuracy: 1e-6)
        XCTAssertEqual(StylizedTitleLogoService.currentCacheSchemaVersion, 5)

        let stdKey = StylizedTitleLogoService.normalizedTitleCacheKey(
            title: "斗罗大陆2：绝世唐门",
            year: "2023",
            wantMotionComic: false
        )
        let mcKey = StylizedTitleLogoService.normalizedTitleCacheKey(
            title: "斗罗大陆2：绝世唐门",
            year: "2023",
            wantMotionComic: true
        )
        XCTAssertTrue(stdKey.hasSuffix("|mc0"), "Standard work cache key must end with |mc0, got \(stdKey)")
        XCTAssertTrue(mcKey.hasSuffix("|mc1"), "Motion comic cache key must end with |mc1, got \(mcKey)")
        XCTAssertNotEqual(stdKey, mcKey)

        XCTAssertFalse(
            SeriesScraperService.isAllowedArtworkCandidate(
                wantMotionComic: false,
                candidateTitle: "斗罗大陆2：绝世唐门 动态漫画"
            )
        )
        XCTAssertFalse(
            SeriesScraperService.isAllowedArtworkCandidate(
                wantMotionComic: false,
                candidateTitle: "斗罗大陆2：绝世唐门",
                candidateContext: "距离上线倒计时3天"
            )
        )
        XCTAssertTrue(
            SeriesScraperService.isAllowedArtworkCandidate(
                wantMotionComic: false,
                candidateTitle: "斗罗大陆2：绝世唐门"
            )
        )
        XCTAssertTrue(
            SeriesScraperService.isAllowedArtworkCandidate(
                wantMotionComic: true,
                candidateTitle: "斗罗大陆2：绝世唐门 动态漫画"
            )
        )
        XCTAssertFalse(
            SeriesScraperService.isAllowedArtworkCandidate(
                wantMotionComic: true,
                candidateTitle: "斗罗大陆2：绝世唐门"
            ),
            "wantMotionComic: true must require a motion-comic cue and reject regular 3D anime"
        )

        // 6B. Domestic official logo parsers (Tencent Video & iQIYI) extract official logo fields & filter motion-comic / countdown spam
        let tencentMockHtml = """
        <script>window.__INITIAL_STATE__ = {
          "cards": [
            {"title":"斗罗大陆2：绝世唐门","image_title":"https://cdn.marco.test/qq/douluo2_official_title.png","title_logo":"https://cdn.marco.test/qq/douluo2_official_logo.png"},
            {"title":"斗罗大陆2：绝世唐门 动态漫画","name_pic":"https://cdn.marco.test/qq/douluo2_motion_comic.png"},
            {"title":"斗罗大陆2：绝世唐门 距离上线倒计时3天","title_img":"https://cdn.marco.test/qq/douluo2_countdown_spam.png"}
          ]
        };</script>
        """
        let tencentUrls = StylizedTitleLogoService.parseTencentOfficialLogoUrls(
            html: tencentMockHtml,
            targetTitle: "斗罗大陆2：绝世唐门",
            wantMotionComic: false
        )
        XCTAssertTrue(tencentUrls.contains("https://cdn.marco.test/qq/douluo2_official_title.png"))
        XCTAssertTrue(tencentUrls.contains("https://cdn.marco.test/qq/douluo2_official_logo.png"))
        XCTAssertFalse(tencentUrls.contains("https://cdn.marco.test/qq/douluo2_motion_comic.png"))
        XCTAssertFalse(tencentUrls.contains("https://cdn.marco.test/qq/douluo2_countdown_spam.png"))

        let iqiyiMockHtml = """
        <script>window.__NUXT__ = {
          "items": [
            {"albumName":"庆余年","name_pic":"https://cdn.marco.test/iq/qyn_name_pic.png","title_img":"https://cdn.marco.test/iq/qyn_title_img.png"},
            {"albumName":"庆余年 动态漫画","title_logo":"https://cdn.marco.test/iq/qyn_mc_logo.png"},
            {"albumName":"庆余年 开播倒计时2天","image_title":"https://cdn.marco.test/iq/qyn_countdown.png"}
          ]
        };</script>
        """
        let iqiyiUrls = StylizedTitleLogoService.parseIqiyiOfficialLogoUrls(
            html: iqiyiMockHtml,
            targetTitle: "庆余年",
            wantMotionComic: false
        )
        XCTAssertTrue(iqiyiUrls.contains("https://cdn.marco.test/iq/qyn_name_pic.png"))
        XCTAssertTrue(iqiyiUrls.contains("https://cdn.marco.test/iq/qyn_title_img.png"))
        XCTAssertFalse(iqiyiUrls.contains("https://cdn.marco.test/iq/qyn_mc_logo.png"))
        XCTAssertFalse(iqiyiUrls.contains("https://cdn.marco.test/iq/qyn_countdown.png"))

        // 6C. TransparentLogoValidator(strict: true): accepts 2-char square-ish aspect (~1.15, ~0.28 transparency, 1 opaque corner) & rejects solid banner
        #if canImport(CoreGraphics) && canImport(ImageIO)
        let twoCharLogoPng = try makeTwoCharSquareLogoWithOneOpaqueCornerPng()
        let twoCharCheck = TransparentLogoValidator.validate(imageData: twoCharLogoPng, strict: true)
        XCTAssertTrue(
            twoCharCheck.isValid,
            "2-char square-ish transparent logo with 1 opaque corner must pass strict validation (reason=\(twoCharCheck.reason), aspect=\(twoCharCheck.trimmedAspectRatio), tr=\(twoCharCheck.transparentRatio))"
        )
        XCTAssertGreaterThanOrEqual(twoCharCheck.trimmedAspectRatio, 1.05)
        XCTAssertLessThanOrEqual(twoCharCheck.trimmedAspectRatio, 1.35)
        XCTAssertGreaterThanOrEqual(twoCharCheck.transparentRatio, 0.20)

        let solidBannerPng = try makeSolidBannerPng()
        let bannerCheck = TransparentLogoValidator.validate(imageData: solidBannerPng, strict: true)
        XCTAssertFalse(bannerCheck.isValid, "Edge-to-edge solid banner must be rejected by strict TransparentLogoValidator")
        #endif

        // 6D. CoreText transparent PNGs + 100% OCR on TMDB zh-tagged festival logo + foreign AU drama English fallback
        XCTAssertFalse(
            StylizedTitleLogoService.expectsChineseScript(
                title: "危险看护",
                area: "澳剧",
                tmdbOriginalLanguage: "en",
                tmdbOriginCountries: ["AU"]
            ),
            "Australian drama 危险看护 (en/AU) must have expectsChineseScript == false"
        )

        #if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO) && canImport(Vision)
        let festivalPng = try makeCoreTextWordmarkPng(
            text: "北京国际电影节",
            fontName: "PingFangSC-Semibold",
            fontSize: 68.0,
            width: 720,
            height: 180
        )
        let interstellarPng = try makeCoreTextWordmarkPng(
            text: "星际穿越",
            fontName: "PingFangSC-Semibold",
            fontSize: 74.0,
            width: 560,
            height: 180
        )
        let watchingYouPng = try makeCoreTextWordmarkPng(
            text: "Watching You",
            fontName: "Helvetica-Bold",
            fontSize: 62.0,
            width: 600,
            height: 160
        )

        // Warm up Vision OCR and assert direct verifier outcomes before timed TMDB resolveLogo runs
        let festivalOcr = LogoTitleContentVerifier.verify(imageData: festivalPng, targetTitle: "星际穿越")
        XCTAssertFalse(festivalOcr.accepted, "Festival logo must fail Vision OCR verification")
        XCTAssertTrue(
            festivalOcr.reason.hasPrefix("watermark_or_spam_rejected"),
            "Expected festival blacklist rejection reason, got: \(festivalOcr.reason) (text=\(festivalOcr.recognizedText))"
        )
        let interstellarOcr = LogoTitleContentVerifier.verify(imageData: interstellarPng, targetTitle: "星际穿越")
        XCTAssertTrue(
            interstellarOcr.accepted,
            "Valid 星际穿越 CoreText PNG must pass Vision OCR (reason=\(interstellarOcr.reason), text=\(interstellarOcr.recognizedText))"
        )
        let watchingYouOcr = LogoTitleContentVerifier.verify(
            imageData: watchingYouPng,
            targetTitle: "危险看护",
            originalTitle: "Watching You"
        )
        XCTAssertTrue(
            watchingYouOcr.accepted,
            "Valid Watching You CoreText PNG must pass Vision OCR (reason=\(watchingYouOcr.reason), text=\(watchingYouOcr.recognizedText))"
        )

        let tmdbMode = V17LockedBox<String>("festival_only")
        V17MockURLProtocol.setHandler { req in
            guard let url = req.url, let host = url.host?.lowercased() else {
                return .text("Not Found", statusCode: 404)
            }
            if host == "api.themoviedb.org" {
                let mode = tmdbMode.value
                if url.path.contains("/3/search/") {
                    if mode == "watching_you_en" {
                        return .json([
                            "results": [[
                                "id": 259917,
                                "media_type": "tv",
                                "name": "危险看护",
                                "original_name": "Watching You",
                                "original_language": "en",
                                "origin_country": ["AU"],
                                "first_air_date": "2024-06-01",
                                "popularity": 72.0,
                            ]],
                        ])
                    }
                    return .json([
                        "results": [[
                            "id": 157336,
                            "media_type": "movie",
                            "title": "星际穿越",
                            "original_title": "Interstellar",
                            "original_language": "en",
                            "origin_country": ["US"],
                            "release_date": "2014-11-07",
                            "popularity": 95.0,
                        ]],
                    ])
                }
                if url.path.contains("/3/movie/157336/images") {
                    if mode == "festival_only" {
                        return .json([
                            "logos": [[
                                "file_path": "/v17_festival_bad.png",
                                "iso_639_1": "zh",
                                "width": 720,
                                "height": 180,
                                "vote_average": 9.8,
                            ]],
                        ])
                    }
                    return .json([
                        "logos": [
                            [
                                "file_path": "/v17_festival_bad.png",
                                "iso_639_1": "zh",
                                "width": 720,
                                "height": 180,
                                "vote_average": 9.8,
                            ],
                            [
                                "file_path": "/v17_interstellar_zh_ok.png",
                                "iso_639_1": "zh",
                                "width": 560,
                                "height": 180,
                                "vote_average": 6.5,
                            ],
                        ],
                    ])
                }
                if url.path.contains("/3/tv/259917/images") {
                    return .json([
                        "logos": [[
                            "file_path": "/v17_watching_you_en_ok.png",
                            "iso_639_1": "en",
                            "width": 600,
                            "height": 160,
                            "vote_average": 8.5,
                        ]],
                    ])
                }
            }
            if host == "image.tmdb.org" {
                if url.path.hasSuffix("/v17_festival_bad.png") {
                    return .data(festivalPng, statusCode: 200, contentType: "image/png")
                }
                if url.path.hasSuffix("/v17_interstellar_zh_ok.png") {
                    return .data(interstellarPng, statusCode: 200, contentType: "image/png")
                }
                if url.path.hasSuffix("/v17_watching_you_en_ok.png") {
                    return .data(watchingYouPng, statusCode: 200, contentType: "image/png")
                }
            }
            return .text("Not Found", statusCode: 404)
        }

        let logoSession = makeMockSession()
        defer { logoSession.invalidateAndCancel() }
        let logoService = StylizedTitleLogoService(
            cacheDirectory: tempRoot.appendingPathComponent("v17_logo_cache", isDirectory: true)
        )
        defer { logoService.clearAllCaches() }

        let interstellarVideo = CmsVideo(id: "v17_interstellar", title: "星际穿越", year: "2014", area: "美国")

        // Case 1: Only zh-tagged festival logo -> MUST be rejected (nil)
        tmdbMode.withLock { $0 = "festival_only" }
        let rejectedFestival = await logoService.resolveLogo(
            for: interstellarVideo,
            tmdbApiKey: "v17_mock_tmdb_key",
            isPrivate: false,
            session: logoSession
        )
        XCTAssertNil(rejectedFestival, "TMDB zh-tagged 北京国际电影节 logo must be rejected by 100% OCR + festival blacklist")

        // Case 2: Festival logo (higher vote) + valid 星际穿越 logo -> rejects festival & accepts 星际穿越
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        logoService.clearAllCaches()
        tmdbMode.withLock { $0 = "festival_then_valid" }
        let acceptedInterstellar = await logoService.resolveLogo(
            for: interstellarVideo,
            tmdbApiKey: "v17_mock_tmdb_key",
            isPrivate: false,
            session: logoSession
        )
        let okInterstellar = try XCTUnwrap(acceptedInterstellar, "Valid zh-tagged 星际穿越 logo must be accepted")
        XCTAssertTrue(okInterstellar.sourceUrl.contains("v17_interstellar_zh_ok.png"))

        // Case 3: Australian drama 危险看护 with zero zh logos -> falls back to & accepts official en ClearLogo ("Watching You")
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        logoService.clearAllCaches()
        tmdbMode.withLock { $0 = "watching_you_en" }
        let ausDrama = CmsVideo(id: "v17_watching_you", title: "危险看护", year: "2024", area: "澳剧")
        let acceptedAusEnglish = await logoService.resolveLogo(
            for: ausDrama,
            tmdbApiKey: "v17_mock_tmdb_key",
            isPrivate: false,
            session: logoSession
        )
        let okAusLogo = try XCTUnwrap(acceptedAusEnglish, "Australian drama 危险看护 must accept official TMDB en ClearLogo (Watching You)")
        XCTAssertTrue(okAusLogo.sourceUrl.contains("v17_watching_you_en_ok.png"))
        #endif

        // 6E. EpisodeScraperService zero-hallucination for Australian drama 危险看护 (area: "澳剧", year: "2024")
        let unrelatedTitleBaikeHtml = "<html><head><title>危险的爱_360百科</title></head><body><h1>危险的爱</h1></body></html>"
        XCTAssertFalse(
            EpisodeScraperService.verify360BaikeDocumentMatches(
                html: unrelatedTitleBaikeHtml,
                targetTitle: "危险看护",
                year: "2024",
                area: "澳剧"
            ),
            "360 Baike must reject unrelated title 危险的爱"
        )
        let mainlandMismatchBaikeHtml = """
        <html>
        <head><title>危险看护_360百科</title></head>
        <body>
          <h1>危险看护</h1>
          <div class="card">制片地区：中国大陆 首播时间：2024年</div>
          <dl>
            <dt>第1集</dt>
            <dd>杨志强和常丽在中秋节教师节重逢，展开一段家庭风波。</dd>
          </dl>
        </body>
        </html>
        """
        XCTAssertFalse(
            EpisodeScraperService.verify360BaikeDocumentMatches(
                html: mainlandMismatchBaikeHtml,
                targetTitle: "危险看护",
                year: "2024",
                area: "澳剧"
            ),
            "360 Baike must reject Mainland China entry mismatched to Australian drama 澳剧"
        )
        let matchingAusBaikeHtml = """
        <html>
        <head><title>危险看护_360百科</title></head>
        <body>
          <h1>危险看护</h1>
          <div class="card">制片地区：澳大利亚 首播时间：2024年</div>
        </body>
        </html>
        """
        XCTAssertTrue(
            EpisodeScraperService.verify360BaikeDocumentMatches(
                html: matchingAusBaikeHtml,
                targetTitle: "危险看护",
                year: "2024",
                area: "澳剧"
            )
        )

        let bingRequestCount = V17LockedBox<Int>(0)
        V17MockURLProtocol.setHandler { req in
            guard let url = req.url, let host = url.host?.lowercased() else {
                return .text("Not Found", statusCode: 404)
            }
            if host == "cn.bing.com" {
                bingRequestCount.withLock { $0 += 1 }
                return .text(#"<a m="{&quot;murl&quot;:&quot;https://cdn.marco.test/bing/hallucinated.jpg&quot;}"></a>"#)
            }
            if host == "api.bgm.tv" {
                if url.path.contains("/search/subject/") {
                    return .json([
                        "list": [[
                            "id": 881234,
                            "name": "Dangerous Romance",
                            "name_cn": "危险的恋爱",
                            "air_date": "2024-05-01",
                            "type": 2,
                            "rating": ["score": 7.5],
                        ]],
                    ])
                }
                return .json(["data": []])
            }
            if host == "api.bilibili.com" {
                return .json([
                    "code": 0,
                    "data": [
                        "result": [[
                            "season_id": 99441,
                            "media_id": 99441,
                            "title": "危险游戏",
                            "pubtime": 1714521600,
                            "eps": [[
                                "title": "1",
                                "long_title": "无关分集",
                                "cover": "https://cdn.marco.test/bili/wrong_still.jpg",
                            ]],
                        ]],
                    ],
                ])
            }
            if host == "baike.so.com" {
                if url.path.hasPrefix("/search") {
                    return .text(#"<a href="https://baike.so.com/doc/123456-654321.html">危险看护</a>"#)
                }
                if url.path == "/doc/123456-654321.html" {
                    return .text(mainlandMismatchBaikeHtml)
                }
            }
            if host == "m.douban.com" {
                return .json([
                    "subjects": [
                        "items": [[
                            "target": [
                                "id": "36991234",
                                "title": "危险的爱",
                                "year": "2024",
                                "type": "tv",
                            ],
                        ]],
                    ],
                ])
            }
            return .text("Not Found", statusCode: 404)
        }

        let episodeSession = makeMockSession()
        defer { episodeSession.invalidateAndCancel() }

        let scrapedEpisodes = await EpisodeScraperService.fetchEpisodeMetadata(
            title: "危险看护",
            season: 1,
            year: "2024",
            area: "澳剧",
            session: episodeSession
        )
        let scrapedStills = await EpisodeScraperService.fetchEpisodeStills(
            title: "危险看护",
            count: 10,
            year: "2024",
            season: 1,
            area: "澳剧",
            session: episodeSession
        )
        XCTAssertTrue(scrapedEpisodes.isEmpty, "Zero-hallucination policy must return [] when all candidates are mismatched")
        XCTAssertTrue(scrapedStills.isEmpty, "Zero-hallucination policy must return [] stills without Bing fallback")
        XCTAssertEqual(bingRequestCount.value, 0, "EpisodeScraperService must make ZERO requests to Bing")
    }
}
