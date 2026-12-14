// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif
@testable import MarcoIOSCore

// MARK: - Thread-Safe Helpers & Offline URLProtocol Mock

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ initial: Value) {
        self.storage = initial
    }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    @discardableResult
    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

private final class V3CompatMockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func setHandler(_ newHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let currentHandler = Self.handler
        Self.lock.unlock()
        guard let currentHandler = currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (resp, data) = try currentHandler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// MARK: - Pure-Swift Synthetic DEX 035 & Stored ZIP / `.guard` Builders

private struct SyntheticDexMethodSpec {
    let name: String
    let constStrings: [String]
    let constClassDescriptors: [String]
    let byteArrays: [[UInt8]]
    let shortArrays: [[UInt16]]

    init(
        name: String,
        constStrings: [String] = [],
        constClassDescriptors: [String] = [],
        byteArrays: [[UInt8]] = [],
        shortArrays: [[UInt16]] = []
    ) {
        self.name = name
        self.constStrings = constStrings
        self.constClassDescriptors = constClassDescriptors
        self.byteArrays = byteArrays
        self.shortArrays = shortArrays
    }
}

private struct SyntheticDexClassSpec {
    let descriptor: String
    let superclassDescriptor: String
    let methods: [SyntheticDexMethodSpec]

    init(
        descriptor: String,
        superclassDescriptor: String = "Ljava/lang/Object;",
        methods: [SyntheticDexMethodSpec]
    ) {
        self.descriptor = descriptor
        self.superclassDescriptor = superclassDescriptor
        self.methods = methods
    }
}

private enum SyntheticBinaryBuilder {
    private static func appendU16LE(_ value: UInt16, to out: inout [UInt8]) {
        out.append(UInt8(value & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendU32LE(_ value: UInt32, to out: inout [UInt8]) {
        out.append(UInt8(value & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8((value >> 16) & 0xFF))
        out.append(UInt8((value >> 24) & 0xFF))
    }

    private static func writeU32LE(_ value: UInt32, at offset: Int, in out: inout [UInt8]) {
        out[offset] = UInt8(value & 0xFF)
        out[offset + 1] = UInt8((value >> 8) & 0xFF)
        out[offset + 2] = UInt8((value >> 16) & 0xFF)
        out[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    private static func appendUleb128(_ value: Int, to out: inout [UInt8]) {
        var v = UInt32(max(0, value))
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
    }

    private static func align4(_ out: inout [UInt8]) {
        while out.count % 4 != 0 {
            out.append(0)
        }
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for b in data {
            crc ^= UInt32(b)
            for _ in 0..<8 {
                let mask = UInt32(bitPattern: -Int32(crc & 1))
                crc = (crc >> 1) ^ (0xEDB8_8320 & mask)
            }
        }
        return ~crc
    }

    /// Involution guard header/body transform matching `JarDexAnalyzer.unwrapGuardXor`:
    /// bytes in `{1, 2, 5, 6}` are XORed with `7`.
    static func wrapGuardXor(_ raw: Data) -> Data {
        var bytes = [UInt8](raw)
        for i in 0..<bytes.count {
            let b = bytes[i]
            if b == 1 || b == 2 || b == 5 || b == 6 {
                bytes[i] = b ^ 7
            }
        }
        return Data(bytes)
    }

    /// Builds a spec-compliant Stored ZIP archive with optional APK Signing Block (v2/v3)
    /// inserted before the Central Directory and an optional EOCD trailing comment.
    static func buildStoredZip(
        entries: [(name: String, data: Data)],
        apkSigningBlock: Data = Data(),
        eocdComment: Data = Data()
    ) -> Data {
        var out: [UInt8] = []
        struct EntryRecord {
            let nameBytes: [UInt8]
            let crc: UInt32
            let size: UInt32
            let localHeaderOffset: UInt32
        }
        var records: [EntryRecord] = []
        records.reserveCapacity(entries.count)

        for entry in entries {
            let localOff = UInt32(out.count)
            let nameBytes = Array(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)

            // Local file header (30 bytes + name)
            appendU32LE(0x0403_4B50, to: &out)
            appendU16LE(20, to: &out) // version needed
            appendU16LE(0, to: &out)  // general purpose flags
            appendU16LE(0, to: &out)  // compression method: stored
            appendU16LE(0, to: &out)  // mod time
            appendU16LE(0, to: &out)  // mod date
            appendU32LE(crc, to: &out)
            appendU32LE(size, to: &out)
            appendU32LE(size, to: &out)
            appendU16LE(UInt16(nameBytes.count), to: &out)
            appendU16LE(0, to: &out)  // extra len
            out.append(contentsOf: nameBytes)
            out.append(contentsOf: entry.data)

            records.append(EntryRecord(
                nameBytes: nameBytes,
                crc: crc,
                size: size,
                localHeaderOffset: localOff
            ))
        }

        if !apkSigningBlock.isEmpty {
            out.append(contentsOf: apkSigningBlock)
        }

        let cdOffset = UInt32(out.count)
        for rec in records {
            // Central directory file header (46 bytes + name)
            appendU32LE(0x0201_4B50, to: &out)
            appendU16LE(20, to: &out) // version made by
            appendU16LE(20, to: &out) // version needed
            appendU16LE(0, to: &out)  // flags
            appendU16LE(0, to: &out)  // method: stored
            appendU16LE(0, to: &out)  // mod time
            appendU16LE(0, to: &out)  // mod date
            appendU32LE(rec.crc, to: &out)
            appendU32LE(rec.size, to: &out)
            appendU32LE(rec.size, to: &out)
            appendU16LE(UInt16(rec.nameBytes.count), to: &out)
            appendU16LE(0, to: &out)  // extra len
            appendU16LE(0, to: &out)  // comment len
            appendU16LE(0, to: &out)  // disk start
            appendU16LE(0, to: &out)  // internal attrs
            appendU32LE(0, to: &out)  // external attrs
            appendU32LE(rec.localHeaderOffset, to: &out)
            out.append(contentsOf: rec.nameBytes)
        }
        let cdSize = UInt32(out.count) - cdOffset

        // End of Central Directory (22 bytes + comment)
        appendU32LE(0x0605_4B50, to: &out)
        appendU16LE(0, to: &out) // disk number
        appendU16LE(0, to: &out) // cd start disk
        appendU16LE(UInt16(records.count), to: &out)
        appendU16LE(UInt16(records.count), to: &out)
        appendU32LE(cdSize, to: &out)
        appendU32LE(cdOffset, to: &out)
        appendU16LE(UInt16(eocdComment.count), to: &out)
        out.append(contentsOf: eocdComment)

        return Data(out)
    }

    /// Builds a minimal valid DEX 035 binary with `string_ids`, `type_ids`, `proto_ids`,
    /// `method_ids`, `class_defs`, `class_data_item`, and Dalvik `code_item` instructions
    /// (`const-string` `0x1a`, `const-class` `0x1c`, `fill-array-data` `0x26` + `0x0300`).
    static func buildDex035(classes: [SyntheticDexClassSpec]) -> Data {
        var stringSet = Set<String>(["V", "Ljava/lang/Object;"])
        var typeSet = Set<String>(["V", "Ljava/lang/Object;"])

        for cls in classes {
            stringSet.insert(cls.descriptor)
            typeSet.insert(cls.descriptor)
            stringSet.insert(cls.superclassDescriptor)
            typeSet.insert(cls.superclassDescriptor)
            for m in cls.methods {
                stringSet.insert(m.name)
                for s in m.constStrings { stringSet.insert(s) }
                for d in m.constClassDescriptors {
                    stringSet.insert(d)
                    typeSet.insert(d)
                }
            }
        }

        let sortedStrings = Array(stringSet).sorted()
        var stringIndex: [String: Int] = [:]
        for (i, s) in sortedStrings.enumerated() { stringIndex[s] = i }

        let sortedTypes = Array(typeSet).sorted()
        var typeIndex: [String: Int] = [:]
        for (i, t) in sortedTypes.enumerated() { typeIndex[t] = i }

        struct MethodEntry {
            let classTypeIdx: Int
            let nameStringIdx: Int
            let spec: SyntheticDexMethodSpec
        }
        var allMethods: [MethodEntry] = []
        var classMethodIndices: [[Int]] = []
        for cls in classes {
            var indices: [Int] = []
            for m in cls.methods {
                let mIdx = allMethods.count
                allMethods.append(MethodEntry(
                    classTypeIdx: typeIndex[cls.descriptor]!,
                    nameStringIdx: stringIndex[m.name]!,
                    spec: m
                ))
                indices.append(mIdx)
            }
            classMethodIndices.append(indices)
        }

        let headerSize = 112
        let stringIdsOff = headerSize
        let typeIdsOff = stringIdsOff + sortedStrings.count * 4
        let protoIdsOff = typeIdsOff + sortedTypes.count * 4
        let methodIdsOff = protoIdsOff + 12 // 1 void proto
        let classDefsOff = methodIdsOff + allMethods.count * 8
        let dataOff = classDefsOff + classes.count * 32

        var out = [UInt8](repeating: 0, count: dataOff)

        // Header magic `dex\n035\0`
        let magic: [UInt8] = [0x64, 0x65, 0x78, 0x0A, 0x30, 0x33, 0x35, 0x00]
        for i in 0..<8 { out[i] = magic[i] }
        writeU32LE(UInt32(headerSize), at: 36, in: &out)
        writeU32LE(0x1234_5678, at: 40, in: &out)
        writeU32LE(UInt32(sortedStrings.count), at: 56, in: &out)
        writeU32LE(UInt32(stringIdsOff), at: 60, in: &out)
        writeU32LE(UInt32(sortedTypes.count), at: 64, in: &out)
        writeU32LE(UInt32(typeIdsOff), at: 68, in: &out)
        writeU32LE(1, at: 72, in: &out) // proto_ids_size
        writeU32LE(UInt32(protoIdsOff), at: 76, in: &out)
        writeU32LE(0, at: 80, in: &out) // field_ids_size
        writeU32LE(0, at: 84, in: &out) // field_ids_off
        writeU32LE(UInt32(allMethods.count), at: 88, in: &out)
        writeU32LE(allMethods.isEmpty ? 0 : UInt32(methodIdsOff), at: 92, in: &out)
        writeU32LE(UInt32(classes.count), at: 96, in: &out)
        writeU32LE(classes.isEmpty ? 0 : UInt32(classDefsOff), at: 100, in: &out)

        // Write type_ids
        for (i, t) in sortedTypes.enumerated() {
            writeU32LE(UInt32(stringIndex[t]!), at: typeIdsOff + i * 4, in: &out)
        }

        // Write proto_ids[0]: `V()`
        writeU32LE(UInt32(stringIndex["V"]!), at: protoIdsOff, in: &out)
        writeU32LE(UInt32(typeIndex["V"]!), at: protoIdsOff + 4, in: &out)
        writeU32LE(0, at: protoIdsOff + 8, in: &out)

        // Write method_ids
        for (i, m) in allMethods.enumerated() {
            let off = methodIdsOff + i * 8
            out[off] = UInt8(m.classTypeIdx & 0xFF)
            out[off + 1] = UInt8((m.classTypeIdx >> 8) & 0xFF)
            out[off + 2] = 0 // proto_idx = 0
            out[off + 3] = 0
            writeU32LE(UInt32(m.nameStringIdx), at: off + 4, in: &out)
        }

        // Data section: string_data_items
        for (i, s) in sortedStrings.enumerated() {
            let strOff = out.count
            writeU32LE(UInt32(strOff), at: stringIdsOff + i * 4, in: &out)
            appendUleb128(s.utf16.count, to: &out)
            out.append(contentsOf: s.utf8)
            out.append(0)
        }

        // Data section: code_items
        var methodCodeOffsets = [Int](repeating: 0, count: allMethods.count)
        for (mIdx, m) in allMethods.enumerated() {
            align4(&out)
            methodCodeOffsets[mIdx] = out.count

            var insns: [UInt16] = []
            for s in m.spec.constStrings {
                insns.append(0x001A) // const-string v0, string@BBBB
                insns.append(UInt16(stringIndex[s]!))
            }
            for d in m.spec.constClassDescriptors {
                insns.append(0x001C) // const-class v0, type@BBBB
                insns.append(UInt16(typeIndex[d]!))
            }

            enum ArrayPayload {
                case bytes([UInt8])
                case shorts([UInt16])
            }
            var fillSites: [(fillUnit: Int, payload: ArrayPayload)] = []
            for bArr in m.spec.byteArrays {
                let fillUnit = insns.count
                insns.append(contentsOf: [0x0026, 0x0000, 0x0000]) // fill-array-data v0, +rel
                fillSites.append((fillUnit, .bytes(bArr)))
            }
            for sArr in m.spec.shortArrays {
                let fillUnit = insns.count
                insns.append(contentsOf: [0x0026, 0x0000, 0x0000]) // fill-array-data v0, +rel
                fillSites.append((fillUnit, .shorts(sArr)))
            }

            insns.append(0x000E) // return-void

            for site in fillSites {
                if insns.count % 2 != 0 {
                    insns.append(0x0000) // nop for 4-byte payload alignment
                }
                let payloadUnit = insns.count
                let rel = UInt32(bitPattern: Int32(payloadUnit - site.fillUnit))
                insns[site.fillUnit + 1] = UInt16(rel & 0xFFFF)
                insns[site.fillUnit + 2] = UInt16((rel >> 16) & 0xFFFF)

                switch site.payload {
                case .bytes(let arr):
                    let count = UInt32(arr.count)
                    insns.append(0x0300) // fill-array-data-payload
                    insns.append(1)      // element_width = 1
                    insns.append(UInt16(count & 0xFFFF))
                    insns.append(UInt16((count >> 16) & 0xFFFF))
                    var bi = 0
                    while bi < arr.count {
                        let lo = UInt16(arr[bi])
                        let hi: UInt16 = (bi + 1 < arr.count) ? UInt16(arr[bi + 1]) : 0
                        insns.append(lo | (hi << 8))
                        bi += 2
                    }
                case .shorts(let arr):
                    let count = UInt32(arr.count)
                    insns.append(0x0300) // fill-array-data-payload
                    insns.append(2)      // element_width = 2
                    insns.append(UInt16(count & 0xFFFF))
                    insns.append(UInt16((count >> 16) & 0xFFFF))
                    insns.append(contentsOf: arr)
                }
            }

            // code_item header (16 bytes)
            appendU16LE(4, to: &out) // registers_size
            appendU16LE(0, to: &out) // ins_size
            appendU16LE(0, to: &out) // outs_size
            appendU16LE(0, to: &out) // tries_size
            appendU32LE(0, to: &out) // debug_info_off
            appendU32LE(UInt32(insns.count), to: &out)
            for unit in insns {
                appendU16LE(unit, to: &out)
            }
        }

        // Data section: class_data_items + class_defs
        for (cIdx, cls) in classes.enumerated() {
            let classDataOff = out.count
            let mIndices = classMethodIndices[cIdx]
            appendUleb128(0, to: &out)             // static_fields_size
            appendUleb128(0, to: &out)             // instance_fields_size
            appendUleb128(mIndices.count, to: &out) // direct_methods_size
            appendUleb128(0, to: &out)             // virtual_methods_size
            var prevMethodIdx = 0
            for mIdx in mIndices {
                appendUleb128(mIdx - prevMethodIdx, to: &out)
                appendUleb128(0x0009, to: &out) // ACC_PUBLIC | ACC_STATIC
                appendUleb128(methodCodeOffsets[mIdx], to: &out)
                prevMethodIdx = mIdx
            }

            let defOff = classDefsOff + cIdx * 32
            writeU32LE(UInt32(typeIndex[cls.descriptor]!), at: defOff, in: &out)
            writeU32LE(0x0001, at: defOff + 4, in: &out)
            writeU32LE(UInt32(typeIndex[cls.superclassDescriptor]!), at: defOff + 8, in: &out)
            writeU32LE(0, at: defOff + 12, in: &out)
            writeU32LE(0xFFFF_FFFF, at: defOff + 16, in: &out)
            writeU32LE(0, at: defOff + 20, in: &out)
            writeU32LE(UInt32(classDataOff), at: defOff + 24, in: &out)
            writeU32LE(0, at: defOff + 28, in: &out)
        }

        align4(&out)
        let totalSize = UInt32(out.count)
        writeU32LE(totalSize, at: 32, in: &out)
        writeU32LE(totalSize - UInt32(dataOff), at: 104, in: &out)
        writeU32LE(UInt32(dataOff), at: 108, in: &out)
        return Data(out)
    }

    static func xorBytes(_ text: String, key: UInt8) -> [UInt8] {
        Array(text.utf8).map { $0 ^ key }
    }

    static func xorShorts(_ text: String, mask: UInt16) -> [UInt16] {
        text.utf16.map { $0 ^ mask }
    }
}

// MARK: - V3 Compatibility & Media Tests

final class V3CompatAndMediaTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        JarDexAnalyzer.clearCacheForTesting()
        CspRuleEngines.clearCacheForTesting()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoV3CompatTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        V3CompatMockURLProtocol.setHandler(nil)
        JarDexAnalyzer.clearCacheForTesting()
        CspRuleEngines.clearCacheForTesting()
        if let tempRoot = tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [V3CompatMockURLProtocol.self]
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg)
    }

    private static func makeHttpResponse(
        url: URL,
        statusCode: Int = 200,
        headers: [String: String] = ["Content-Type": "application/json; charset=utf-8"]
    ) throws -> HTTPURLResponse {
        try XCTUnwrap(
            HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )
        )
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    /// Builds a deterministic RGBA PNG with transparent background (`alpha == 0`)
    /// and solid white (`alpha == 255`) filled rectangles for `TransparentLogoValidator` tests.
    private func makeSyntheticRgbaPng(
        width: Int,
        height: Int,
        opaqueRects: [(x: Int, y: Int, w: Int, h: Int)]
    ) throws -> Data {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        for rect in opaqueRects {
            let x0 = max(0, rect.x)
            let y0 = max(0, rect.y)
            let x1 = min(width, rect.x + rect.w)
            let y1 = min(height, rect.y + rect.h)
            guard x1 > x0, y1 > y0 else { continue }
            for y in y0..<y1 {
                let row = y * bytesPerRow
                for x in x0..<x1 {
                    let off = row + x * 4
                    pixels[off] = 255
                    pixels[off + 1] = 255
                    pixels[off + 2] = 255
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
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                )
            )
            return try XCTUnwrap(ctx.makeImage())
        }

        let out = NSMutableData()
        let dest = try XCTUnwrap(
            CGImageDestinationCreateWithData(
                out as CFMutableData,
                "public.png" as CFString,
                1,
                nil
            )
        )
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }
    #endif

    // MARK: - 1. JarDexAnalyzer Multi-DEX, XOR String Table, .guard Unwrap, APK Sig v2/v3, ;md5; & assets/

    func testJarDexAnalyzerMultiDexGuardXorBase64AssetsAndMd5Fallback() async throws {
        // Guard-wrapped DEX: primary spider class referencing superclass in outer classes.dex
        // and merge helper in outer classes2.dex, plus Base64 URL, AES key/IV, UA, and XOR byte[]/short[] payloads
        let b64Url = Data("https://b64.marco.test/api.php/v1.vod".utf8).base64EncodedString()
        let xorBytePayload = SyntheticBinaryBuilder.xorBytes(
            "https://xorbyte.marco.test/api.php/app/nav",
            key: 0x5A
        )
        let xorShortPayload = SyntheticBinaryBuilder.xorShorts(
            "https://xorshort.marco.test/xgapp.php/v2",
            mask: 0x03A7
        )

        let guardDex = SyntheticBinaryBuilder.buildDex035(classes: [
            SyntheticDexClassSpec(
                descriptor: "Lcom/github/catvod/spider/DemoSpider;",
                superclassDescriptor: "Lcom/github/catvod/spider/DemoBase;",
                methods: [
                    SyntheticDexMethodSpec(
                        name: "init",
                        constStrings: [
                            b64Url,
                            "AES/CBC/PKCS5Padding",
                            "k9m2p5q8r1s4t7v0",
                            "iv34ab56cd78ef90",
                            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) MarcoDexTest/1.0",
                        ],
                        constClassDescriptors: [
                            "Lcom/github/catvod/spider/merge/DemoHelper;",
                        ],
                        byteArrays: [xorBytePayload],
                        shortArrays: [xorShortPayload]
                    ),
                ]
            ),
        ])
        let innerGuardZip = SyntheticBinaryBuilder.buildStoredZip(entries: [
            (name: "classes.dex", data: guardDex),
        ])
        let guardBlob = SyntheticBinaryBuilder.wrapGuardXor(innerGuardZip)

        // Outer classes.dex: superclass DemoBase
        let outerDex1 = SyntheticBinaryBuilder.buildDex035(classes: [
            SyntheticDexClassSpec(
                descriptor: "Lcom/github/catvod/spider/DemoBase;",
                methods: [
                    SyntheticDexMethodSpec(
                        name: "baseEndpoint",
                        constStrings: [
                            "https://dex1.marco.test/api.php/provide/vod",
                        ]
                    ),
                ]
            ),
        ])

        // Outer classes2.dex: merge helper referenced by DemoSpider + WexSpecial variant class
        let outerDex2 = SyntheticBinaryBuilder.buildDex035(classes: [
            SyntheticDexClassSpec(
                descriptor: "Lcom/github/catvod/spider/merge/DemoHelper;",
                methods: [
                    SyntheticDexMethodSpec(
                        name: "helperUrl",
                        constStrings: [
                            "https://dex2-merge.marco.test/api/v1/catalog",
                        ]
                    ),
                ]
            ),
            SyntheticDexClassSpec(
                descriptor: "Lcom/github/catvod/spider/WexSpecial;",
                methods: [
                    SyntheticDexMethodSpec(
                        name: "initV119",
                        constStrings: [
                            "https://wex-special.marco.test/api.php/getappapi.index/initV119",
                        ]
                    ),
                ]
            ),
        ])

        let embeddedRuleJson = """
        {
          "首页推荐链接": "https://xyq-asset.marco.test/",
          "分类名称": "电影&剧集",
          "分类值": "1&2",
          "首页片单列表数组规则": "ul.grid&&li,0",
          "分类片单标题": "a&&title",
          "分类片单链接": "a&&href"
        }
        """

        // Build synthetic APK Signing Block v2/v3 magic before Central Directory + trailing EOCD comment
        var apkSigBlock = Data(repeating: 0x00, count: 32)
        apkSigBlock.append(Data("APK Sig Block 42".utf8))
        let jarData = SyntheticBinaryBuilder.buildStoredZip(
            entries: [
                (name: "classes.dex", data: outerDex1),
                (name: "classes2.dex", data: outerDex2),
                (name: "assets/custom.guard", data: guardBlob),
                (name: "assets/xyq/demo_site.json", data: Data(embeddedRuleJson.utf8)),
            ],
            apkSigningBlock: apkSigBlock,
            eocdComment: Data("signed-by-marco-v3-test".utf8)
        )

        // 1a. Analyze DemoSpider using lowercase api to verify case-insensitive matching across all 3 DEXes
        let analysis = JarDexAnalyzer.analyze(
            jarData: jarData,
            api: "csp_demospider",
            siteKey: "demo_site",
            siteName: "演示站点"
        )
        XCTAssertEqual(analysis.matchedClassDescriptor, "Lcom/github/catvod/spider/DemoSpider;")
        XCTAssertEqual(analysis.superclassDescriptor, "Lcom/github/catvod/spider/DemoBase;")
        XCTAssertGreaterThanOrEqual(analysis.dexCount, 3)

        // Domains from .guard (Base64 + XOR byte[] + XOR short[]), outer classes.dex, and outer classes2.dex
        XCTAssertTrue(analysis.candidateDomains.contains("https://b64.marco.test"))
        XCTAssertTrue(analysis.candidateDomains.contains("https://xorbyte.marco.test"))
        XCTAssertTrue(analysis.candidateDomains.contains("https://xorshort.marco.test"))
        XCTAssertTrue(analysis.candidateDomains.contains("https://dex1.marco.test"))
        XCTAssertTrue(analysis.candidateDomains.contains("https://dex2-merge.marco.test"))

        XCTAssertTrue(analysis.allExtractedUrls.contains("https://b64.marco.test/api.php/v1.vod"))
        XCTAssertTrue(analysis.allExtractedUrls.contains("https://xorbyte.marco.test/api.php/app/nav"))
        XCTAssertTrue(analysis.allExtractedUrls.contains("https://xorshort.marco.test/xgapp.php/v2"))
        XCTAssertTrue(analysis.apiPaths.contains("/api.php/v1.vod"))
        XCTAssertTrue(analysis.apiPaths.contains("/api.php/app/nav"))
        XCTAssertTrue(analysis.apiPaths.contains("/xgapp.php/v2"))
        XCTAssertTrue(analysis.apiPaths.contains("/api.php/provide/vod"))
        XCTAssertTrue(analysis.aesKeys.contains("k9m2p5q8r1s4t7v0"))
        XCTAssertTrue(analysis.aesIvs.contains("iv34ab56cd78ef90"))
        XCTAssertEqual(
            analysis.userAgents.first,
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) MarcoDexTest/1.0"
        )

        // 1b. Match `Wex*` variant (`csp_Special` -> `Lcom/github/catvod/spider/WexSpecial;`)
        let wexAnalysis = JarDexAnalyzer.analyze(
            jarData: jarData,
            api: "csp_Special",
            siteKey: "special",
            siteName: "Wex测试"
        )
        XCTAssertEqual(wexAnalysis.matchedClassDescriptor, "Lcom/github/catvod/spider/WexSpecial;")
        XCTAssertTrue(wexAnalysis.candidateDomains.contains("https://wex-special.marco.test"))

        // 1c. Embedded `assets/xyq/demo_site.json` extraction with empty extHint
        let extractedRule = JarDexAnalyzer.extractRuleAsset(
            jarData: jarData,
            api: "csp_XYQHiker",
            siteKey: "demo_site",
            siteName: "演示站点",
            extHint: ""
        )
        XCTAssertNotNil(extractedRule)
        XCTAssertTrue(extractedRule?.contains("https://xyq-asset.marco.test/") == true)

        // 1d. `;md5;<wrong>` triggers ONE refresh retry with `_r=` and returns warning without throwing
        let calls = LockedBox<[(url: String, headers: [String: String])]>([])
        let wrongMd5Ref = "https://jar.marco.test/spider.jar;md5;00000000000000000000000000000000"
        let fetchedMismatch = try await JarDexAnalyzer.fetchJarBytes(
            reference: wrongMd5Ref,
            headers: ["X-Test": "1"]
        ) { url, headers in
            calls.withLock { $0.append((url, headers)) }
            return jarData
        }
        XCTAssertEqual(fetchedMismatch.data, jarData)
        XCTAssertFalse(fetchedMismatch.md5Matched)
        XCTAssertNotNil(fetchedMismatch.warning)
        let recordedCalls = calls.value
        XCTAssertEqual(recordedCalls.count, 2)
        XCTAssertEqual(recordedCalls[0].url, "https://jar.marco.test/spider.jar")
        XCTAssertTrue(recordedCalls[1].url.contains("_r="))
        XCTAssertEqual(recordedCalls[1].headers["Cache-Control"], "no-cache")

        // Positive `;md5;<actual>` succeeds in 1 fetch with md5Matched == true
        let actualMd5 = Insecure.MD5.hash(data: jarData).map { String(format: "%02x", $0) }.joined()
        let exactCalls = LockedBox<Int>(0)
        let fetchedExact = try await JarDexAnalyzer.fetchJarBytes(
            reference: "https://jar.marco.test/spider.jar;md5;\(actualMd5)"
        ) { _, _ in
            exactCalls.withLock { $0 += 1 }
            return jarData
        }
        XCTAssertTrue(fetchedExact.md5Matched)
        XCTAssertNil(fetchedExact.warning)
        XCTAssertEqual(exactCalls.value, 1)

        // 1e. Pure P2P classifier
        XCTAssertTrue(JarDexAnalyzer.isPureP2POnlyApi("csp_Thunder"))
        XCTAssertTrue(JarDexAnalyzer.isPureP2POnlyApi("csp_ThunderGuard"))
        XCTAssertTrue(JarDexAnalyzer.isPureP2POnlyApi("csp_P2P"))
        XCTAssertFalse(JarDexAnalyzer.isPureP2POnlyApi("csp_Jianpian"))
        XCTAssertFalse(JarDexAnalyzer.isPureP2POnlyApi("csp_JianpianGuard"))
        XCTAssertFalse(JarDexAnalyzer.isPureP2POnlyApi("csp_Czzy"))
        XCTAssertFalse(JarDexAnalyzer.isPureP2POnlyApi("csp_AppV2"))
    }

    // MARK: - 2. CspRuleEngines Expanded Family + Empty-Ext JAR Asset Fallback

    func testCspRuleEnginesExpandedFamilyXyqHikerJarFallbackAndHiker() async throws {
        // 2a. Expanded rule-engine families must all be supported with `statusOk`
        let ruleApis = [
            "csp_XYQHiker",
            "csp_XYQHikerGuard",
            "csp_XYQBiu",
            "csp_XYQBiuGuard",
            "csp_BiuBiuGuard",
            "csp_XBiubiu2",
            "csp_XPathMacGuard",
            "csp_XPathMacFilterGuard",
            "csp_XBPQFilter",
            "csp_Hiker",
        ]
        for api in ruleApis {
            let withExt = CmsSite(key: "k_\(api)", name: api, type: 3, api: api, ext: "{}")
            XCTAssertTrue(CspRuleEngines.supports(withExt), "\(api) with ext must be supported")
            XCTAssertEqual(withExt.capabilityStatus, CmsSite.statusOk, "\(api) must report statusOk")

            let withJarOnly = CmsSite(
                key: "jar_\(api)",
                name: api,
                type: 3,
                api: api,
                ext: "",
                jar: "https://jar.marco.test/rules.jar"
            )
            XCTAssertTrue(CspRuleEngines.supports(withJarOnly), "\(api) with empty ext + jar must be supported")
            XCTAssertEqual(withJarOnly.capabilityStatus, CmsSite.statusOk)
        }

        // 2b. XYQHiker key aliases (`首页片单列表数组规则`, `分类列表数组规则`, `分类片单标题`)
        // + comma-index selector `ul&&li,0`
        let xyqRuleJson = """
        {
          "首页推荐链接": "https://xyq.marco.test/",
          "分类名称": "电影&剧集",
          "分类值": "1&2",
          "分类链接": "https://xyq.marco.test/cat/{cateId}-{catePg}.html",
          "首页片单列表数组规则": "ul&&li,0",
          "分类列表数组规则": "div.cat-list&&article",
          "分类片单标题": "a&&title",
          "分类片单链接": "a&&href",
          "分类片单图片": "img&&data-src"
        }
        """
        let xyqHomeHtml = """
        <html><body>
          <ul class="shelf">
            <li><a href="/vod/101.html" title="首页第一项"><img data-src="/pic/101.jpg" /></a></li>
            <li><a href="/vod/102.html" title="首页第二项应被逗号索引忽略"><img data-src="/pic/102.jpg" /></a></li>
          </ul>
          <ul class="shelf">
            <li><a href="/vod/201.html" title="第二行首项"><img data-src="/pic/201.jpg" /></a></li>
            <li><a href="/vod/202.html" title="第二行次项应被忽略"><img data-src="/pic/202.jpg" /></a></li>
          </ul>
        </body></html>
        """
        let xyqCatHtml = """
        <html><body>
          <div class="cat-list">
            <article><a href="/vod/301.html" title="分类影片甲"><img data-src="/pic/301.jpg" /></a></article>
            <article><a href="/vod/302.html" title="分类影片乙"><img data-src="/pic/302.jpg" /></a></article>
          </div>
        </body></html>
        """

        let inlineXyqSite = CmsSite(
            key: "xyq_inline",
            name: "XYQHiker内联测试",
            type: 3,
            api: "csp_XYQHiker",
            ext: xyqRuleJson
        )
        let xyqHome = try await CspRuleEngines.homeContent(site: inlineXyqSite) { url, _ in
            XCTAssertEqual(url, "https://xyq.marco.test/")
            return xyqHomeHtml
        }
        XCTAssertEqual(xyqHome.categories.map(\.name), ["电影", "剧集"])
        XCTAssertEqual(xyqHome.listing.videos.map(\.title), ["首页第一项", "第二行首项"])

        let xyqCat = try await CspRuleEngines.categoryContent(
            site: inlineXyqSite,
            categoryId: "2",
            page: 1
        ) { url, _ in
            XCTAssertEqual(url, "https://xyq.marco.test/cat/2-1.html")
            return xyqCatHtml
        }
        XCTAssertEqual(xyqCat.videos.map(\.title), ["分类影片甲", "分类影片乙"])
        XCTAssertEqual(xyqCat.videos[0].poster, "https://xyq.marco.test/pic/301.jpg")

        // 2c. Empty `site.ext` automatically loads rule JSON from synthetic spider.jar `assets/xyq/`
        let rulesJar = SyntheticBinaryBuilder.buildStoredZip(entries: [
            (name: "assets/xyq/xyq_from_jar.json", data: Data(xyqRuleJson.utf8)),
        ])
        let jarXyqSite = CmsSite(
            key: "xyq_from_jar",
            name: "JAR规则站",
            type: 3,
            api: "csp_XYQHikerGuard",
            ext: "",
            jar: "https://jar.marco.test/spider.jar"
        )
        let jarFetchedCount = LockedBox<Int>(0)
        let jarHome = try await CspRuleEngines.homeContent(
            site: jarXyqSite,
            jarBytesFetcher: { url, _ in
                XCTAssertEqual(url, "https://jar.marco.test/spider.jar")
                jarFetchedCount.withLock { $0 += 1 }
                return rulesJar
            },
            fetchText: { _, _ in xyqHomeHtml }
        )
        XCTAssertEqual(jarFetchedCount.value, 1)
        XCTAssertEqual(jarHome.listing.videos.map(\.title), ["首页第一项", "第二行首项"])

        // 2d. `csp_Hiker` rule (`class_name` / `class_url` / `find_rule` with `;` delimiter)
        let hikerRuleJson = """
        {
          "url": "https://hiker.marco.test/list/fyclass-fypage.html",
          "class_name": "电影&剧集",
          "class_url": "movie&tv",
          "find_rule": "div.hiker-card;h3&&Text;img&&src;span.rem&&Text;a&&href"
        }
        """
        let hikerHtml = """
        <html><body>
          <div class="hiker-card">
            <a href="/detail/h1.html"><img src="/posters/h1.jpg" /></a>
            <h3>海阔规则剧集</h3>
            <span class="rem">更新至12集</span>
          </div>
        </body></html>
        """
        let hikerSite = CmsSite(key: "hiker_demo", name: "海阔测试", type: 3, api: "csp_Hiker", ext: hikerRuleJson)
        let hikerUrls = LockedBox<[String]>([])
        let hikerHome = try await CspRuleEngines.homeContent(site: hikerSite) { url, _ in
            hikerUrls.withLock { $0.append(url) }
            return hikerHtml
        }
        XCTAssertEqual(hikerHome.categories.map(\.id), ["movie", "tv"])
        XCTAssertEqual(hikerHome.categories.map(\.name), ["电影", "剧集"])
        XCTAssertEqual(hikerUrls.value.first, "https://hiker.marco.test/list/movie-1.html")
        XCTAssertEqual(hikerHome.listing.videos.count, 1)
        XCTAssertEqual(hikerHome.listing.videos[0].title, "海阔规则剧集")
        XCTAssertEqual(hikerHome.listing.videos[0].remarks, "更新至12集")
        XCTAssertEqual(hikerHome.listing.videos[0].id, "https://hiker.marco.test/detail/h1.html")
    }

    // MARK: - 3. CspBridge AppV2 Root-Domain Probing, .txt Pool, Pipe Ext & AppRJ/AppFox/Nangua/LiteApple

    func testCspBridgeAppV2RootProbeDomainPoolPipeExtAndAppFamilies() async throws {
        // 3a. Bare root domain `https://appv2.marco.test` probes `/api.php/app/nav` (never `?ac=list`)
        let appV2BareSite = CmsSite(
            key: "appv2_bare",
            name: "AppV2裸域",
            type: 3,
            api: "csp_AppV2",
            ext: "https://appv2.marco.test"
        )
        XCTAssertTrue(CspBridge.isAppYsSite(appV2BareSite))
        XCTAssertEqual(appV2BareSite.capabilityStatus, CmsSite.statusOk)

        let probedUrls = LockedBox<[String]>([])
        let bridgeBare = CspBridge(textFetcher: { url, _ in
            probedUrls.withLock { $0.append(url) }
            if url.contains("/api.php/app/nav") {
                return #"{"list":[{"type_id":1,"type_name":"电影"},{"type_id":2,"type_name":"剧集"}]}"#
            }
            if url.contains("/api.php/app/video") {
                return #"{"list":[{"vod_id":"901","vod_name":"星际迷航","vod_pic":"https://img.marco.test/trek.jpg","vod_remarks":"4K"}]}"#
            }
            throw MarcoError.networkFailure("Unexpected URL \(url)")
        })
        let bareHome = try await bridgeBare.homeContent(site: appV2BareSite)
        XCTAssertEqual(bareHome.categories.map(\.name), ["电影", "剧集"])
        XCTAssertEqual(bareHome.videos.map(\.title), ["星际迷航"])
        let recordedBare = probedUrls.value
        XCTAssertTrue(recordedBare.contains { $0.contains("/api.php/app/nav") })
        XCTAssertFalse(recordedBare.contains { $0.contains("ac=list") })

        // Verify fallback probe to `/xgapp.php/v2/nav` when `/api.php/app/` fails
        let xgSite = CmsSite(
            key: "appv2_xg",
            name: "XgApp裸域",
            type: 3,
            api: "csp_AppV2",
            ext: "https://xgapp.marco.test"
        )
        let xgUrls = LockedBox<[String]>([])
        let bridgeXg = CspBridge(textFetcher: { url, _ in
            xgUrls.withLock { $0.append(url) }
            if url.contains("/xgapp.php/v2/nav") {
                return #"{"list":[{"type_id":10,"type_name":"纪录片"}]}"#
            }
            if url.contains("/xgapp.php/v2/video") {
                return #"{"list":[{"vod_id":"902","vod_name":"地球脉动","vod_pic":"https://img.marco.test/planet.jpg"}]}"#
            }
            throw MarcoError.networkFailure("HTTP 404")
        })
        let xgHome = try await bridgeXg.homeContent(site: xgSite)
        XCTAssertEqual(xgHome.categories.map(\.name), ["纪录片"])
        XCTAssertEqual(xgHome.videos.map(\.title), ["地球脉动"])
        XCTAssertTrue(xgUrls.value.contains { $0.contains("/xgapp.php/v2/nav") })

        // 3b. `.txt` dynamic domain pool resolution
        let poolSite = CmsSite(
            key: "appys_pool",
            name: "动态域名池",
            type: 3,
            api: "csp_AppYsV2",
            ext: "https://pool.marco.test/domains.txt"
        )
        let poolSeeds = CspBridge.structuredBackendsForSite(poolSite)
        XCTAssertEqual(poolSeeds.count, 1)
        XCTAssertTrue(poolSeeds[0].isDomainPoolTxt)

        let poolRequested = LockedBox<[String]>([])
        let bridgePool = CspBridge(textFetcher: { url, _ in
            poolRequested.withLock { $0.append(url) }
            if url == "https://pool.marco.test/domains.txt" {
                return """
                // live mirrors
                https://live-pool.marco.test/api.php/app/
                """
            }
            if url.contains("https://live-pool.marco.test/api.php/app/nav") {
                return #"{"list":[{"type_id":1,"type_name":"热播"}]}"#
            }
            if url.contains("https://live-pool.marco.test/api.php/app/video") {
                return #"{"list":[{"vod_id":"501","vod_name":"动态池影片","vod_pic":"https://img.marco.test/pool.jpg"}]}"#
            }
            throw MarcoError.networkFailure("HTTP 404")
        })
        let poolHome = try await bridgePool.homeContent(site: poolSite)
        XCTAssertEqual(poolHome.videos.map(\.title), ["动态池影片"])
        XCTAssertTrue(poolRequested.value.contains("https://pool.marco.test/domains.txt"))
        XCTAssertTrue(poolRequested.value.contains { $0.hasPrefix("https://live-pool.marco.test/api.php/app/") })

        // 3c. Pipe ext parsing (`url|key|iv`) cleanly separates URL from key/iv without corrupting URL
        let pipeSite = CmsSite(
            key: "appys_pipe",
            name: "管道扩展",
            type: 3,
            api: "csp_AppYsV2",
            ext: "https://pipe.marco.test/api.php/app|1234567890abcdef|fedcba0987654321"
        )
        let pipeBackends = CspBridge.structuredBackendsForSite(pipeSite)
        XCTAssertEqual(pipeBackends.count, 1)
        XCTAssertEqual(pipeBackends[0].api, "https://pipe.marco.test/api.php/app")
        XCTAssertFalse(pipeBackends[0].api.contains("|"))
        XCTAssertEqual(pipeBackends[0].aesKey, "1234567890abcdef")
        XCTAssertEqual(pipeBackends[0].aesIv, "fedcba0987654321")

        // 3d. `csp_AppRJ`, `csp_AppFox`, `csp_Nangua`, `csp_LiteApple` support + no false netdisk collision on "4K"
        let nangua4k = CmsSite(
            key: "nangua_4k",
            name: "南瓜4K",
            type: 3,
            api: "csp_Nangua",
            ext: "https://nangua.marco.test"
        )
        let appRj = CmsSite(
            key: "apprj_4k",
            name: "热剧4K",
            type: 3,
            api: "csp_AppRJGuard",
            ext: "https://apprj.marco.test"
        )
        let appFox = CmsSite(
            key: "appfox_4k",
            name: "狐狸4K",
            type: 3,
            api: "csp_AppFox",
            ext: "https://appfox.marco.test"
        )
        let liteApple = CmsSite(
            key: "apple_4k",
            name: "小苹果4K",
            type: 3,
            api: "csp_LiteApple",
            ext: "https://apple.marco.test"
        )

        XCTAssertTrue(CspBridge.isNanguaSite(nangua4k))
        XCTAssertTrue(CspBridge.isAppRjSite(appRj))
        XCTAssertTrue(CspBridge.isAppFoxSite(appFox))
        XCTAssertTrue(CspBridge.isLiteAppleSite(liteApple))

        for appSite in [nangua4k, appRj, appFox, liteApple] {
            XCTAssertFalse(
                CspBridge.isNetdiskSite(appSite),
                "\(appSite.name) (\(appSite.api)) must NOT be misclassified as a netdisk site"
            )
            XCTAssertTrue(CspBridge.isAppYsSite(appSite))
            XCTAssertTrue(CspBridge.hasBuiltinAdapter(appSite))
            XCTAssertEqual(appSite.capabilityStatus, CmsSite.statusOk)
            XCTAssertFalse(CspBridge.structuredBackendsForSite(appSite).isEmpty)
        }
    }

    // MARK: - 4. AppGetNativeClient (AES-128-CBC initV119 & qijiappapi + .txt Pool)

    func testAppGetNativeClientSupportAesRoundtripInitV119AndQijiPool() async throws {
        // 4a. Classifier & flavor detection
        let appGetApis: [(api: String, flavor: AppGetNativeClient.ApiFlavor)] = [
            ("csp_AppGet", .getApp),
            ("csp_Getapp", .getApp),
            ("csp_AppGetGuard", .getApp),
            ("csp_AppQi", .qiji),
            ("csp_Qiji", .qiji),
            ("csp_QijiGuard", .qiji),
            ("csp_App3Q", .app3q),
            ("csp_App3QGuard", .app3q),
        ]
        for entry in appGetApis {
            let s = CmsSite(key: entry.api, name: entry.api, type: 3, api: entry.api, ext: "https://appget.marco.test")
            XCTAssertTrue(AppGetNativeClient.supports(s), "\(entry.api) must be supported by AppGetNativeClient")
            XCTAssertEqual(AppGetNativeClient.preferredFlavor(for: s), entry.flavor)
            XCTAssertEqual(s.capabilityStatus, CmsSite.statusOk)
        }
        XCTAssertFalse(
            AppGetNativeClient.supports(CmsSite(key: "v2", name: "AppV2", type: 3, api: "csp_AppV2"))
        )

        #if canImport(CommonCrypto)
        // 4b. AES-128-CBC encrypt/decrypt roundtrip
        let aesKey = "a1b2c3d4e5f6g7h8"
        let aesIv = "h8g7f6e5d4c3b2a1"
        let samplePlain = #"{"hello":"marco-ios-0.8.0","count":42}"#
        let cipherB64 = try XCTUnwrap(AppGetNativeClient.aesCbcEncryptBase64(samplePlain, key: aesKey, iv: aesIv))
        XCTAssertNotEqual(cipherB64, samplePlain)
        let decrypted = try XCTUnwrap(AppGetNativeClient.aesCbcDecryptBase64(cipherB64, key: aesKey, iv: aesIv))
        XCTAssertEqual(decrypted, samplePlain)

        // 4c. `fetchHome` decrypting encrypted `initV119` response
        let innerHomeJson = """
        {
          "type_list": [
            {"type_id": 1, "type_name": "电影"},
            {"type_id": 2, "type_name": "剧集"}
          ],
          "recommend_list": [
            {
              "vod_id": "7701",
              "vod_name": "密文推荐电影",
              "vod_pic": "https://img.marco.test/enc_7701.jpg",
              "vod_remarks": "蓝光4K"
            }
          ]
        }
        """
        let encryptedData = try XCTUnwrap(AppGetNativeClient.aesCbcEncryptBase64(innerHomeJson, key: aesKey, iv: aesIv))
        let envelope = #"{"code":1,"msg":"ok","data":"\#(encryptedData)"}"#

        let appGetSite = CmsSite(
            key: "appget_enc",
            name: "加密GetApp",
            type: 3,
            api: "csp_AppGet",
            ext: #"{"url":"https://appget.marco.test","dataKey":"\#(aesKey)","dataIv":"\#(aesIv)"}"#
        )
        let capturedRequests = LockedBox<[(url: String, method: String, headers: [String: String])]>([])
        let client = AppGetNativeClient(requestFetcher: { url, method, _, headers in
            capturedRequests.withLock { $0.append((url, method, headers)) }
            if url == "https://appget.marco.test/api.php/getappapi.index/initV119" {
                return envelope
            }
            throw MarcoError.networkFailure("Unexpected URL \(url)")
        })
        let home = try await client.fetchHome(site: appGetSite)
        XCTAssertEqual(home.categories.map(\.name), ["电影", "剧集"])
        XCTAssertEqual(home.listing.videos.count, 1)
        XCTAssertEqual(home.listing.videos[0].id, "7701")
        XCTAssertEqual(home.listing.videos[0].title, "密文推荐电影")
        XCTAssertEqual(capturedRequests.value.first?.method, "POST")
        XCTAssertNotNil(capturedRequests.value.first?.headers["app-api-verify-time"])
        XCTAssertNotNil(capturedRequests.value.first?.headers["app-api-verify-sign"])

        // 4d. `csp_Qiji` with `.txt` dynamic domain pool -> calls `/api.php/qijiappapi.index/initV119`
        let qijiKey = "q1w2e3r4t5y6u7i8"
        let qijiEncrypted = try XCTUnwrap(AppGetNativeClient.aesCbcEncryptBase64(innerHomeJson, key: qijiKey, iv: qijiKey))
        let qijiSite = CmsSite(
            key: "qiji_pool",
            name: "奇迹域名池",
            type: 3,
            api: "csp_QijiGuard",
            ext: #"{"url":"https://pool.marco.test/qiji.txt","dataKey":"\#(qijiKey)"}"#
        )
        let qijiUrls = LockedBox<[String]>([])
        let qijiClient = AppGetNativeClient(requestFetcher: { url, method, _, _ in
            qijiUrls.withLock { $0.append("\(method) \(url)") }
            if url == "https://pool.marco.test/qiji.txt" {
                return "https://qiji-live.marco.test\n"
            }
            if url == "https://qiji-live.marco.test/api.php/qijiappapi.index/initV119" {
                return #"{"code":1,"data":"\#(qijiEncrypted)"}"#
            }
            throw MarcoError.networkFailure("Unexpected \(url)")
        })
        let qijiHome = try await qijiClient.fetchHome(site: qijiSite)
        XCTAssertEqual(qijiHome.listing.videos.first?.title, "密文推荐电影")
        XCTAssertTrue(qijiUrls.value.contains("GET https://pool.marco.test/qiji.txt"))
        XCTAssertTrue(qijiUrls.value.contains("POST https://qiji-live.marco.test/api.php/qijiappapi.index/initV119"))
        #endif
    }

    // MARK: - 5. WoggNetdiskSource, WoggSource, NetdiskSearchSource, MacCmsHtmlFallbackSource & CmsSite.capabilityStatus

    func testWoggNetdiskSearchMacCmsHtmlFallbackAndCapabilityStatus() async throws {
        // 5a. `WoggNetdiskSource.supports` across expanded WoGG-family APIs
        for api in ["csp_Mogg", "csp_Mihdr", "csp_Ouge", "csp_Panta", "csp_Wanou", "csp_WoggGuard"] {
            let s = CmsSite(
                key: "w_\(api)",
                name: api,
                type: 3,
                api: api,
                ext: "https://wogg.marco.test",
                jar: "https://jar.marco.test/wogg.jar"
            )
            XCTAssertTrue(WoggNetdiskSource.supports(s), "\(api) must be supported by WoggNetdiskSource")
            XCTAssertEqual(s.capabilityStatus, CmsSite.statusOk)
        }

        // 5b. `WoggPluginConfiguration.extract` succeeds on synthetic `.guard` JAR WITHOUT `assets/ftyguard_v8.so`
        // AND on direct unguarded `classes.dex` JAR
        let woggGuardDex = SyntheticBinaryBuilder.buildDex035(classes: [
            SyntheticDexClassSpec(
                descriptor: "Lcom/github/catvod/spider/WoGG;",
                methods: [
                    SyntheticDexMethodSpec(
                        name: "getKey",
                        constStrings: [
                            "https://wogg-guard.marco.test",
                            "Mozilla/5.0 (iPhone; MarcoWoggGuard/1.0)",
                        ]
                    ),
                ]
            ),
        ])
        let woggInnerZip = SyntheticBinaryBuilder.buildStoredZip(entries: [
            (name: "classes.dex", data: woggGuardDex),
        ])
        let woggGuardJarNoSo = SyntheticBinaryBuilder.buildStoredZip(entries: [
            (name: "assets/custom_wogg.guard", data: SyntheticBinaryBuilder.wrapGuardXor(woggInnerZip)),
        ])
        let extractedGuardCfg = try WoggPluginConfiguration.extract(from: woggGuardJarNoSo)
        XCTAssertEqual(extractedGuardCfg.origins, ["https://wogg-guard.marco.test"])
        XCTAssertEqual(extractedGuardCfg.userAgent, "Mozilla/5.0 (iPhone; MarcoWoggGuard/1.0)")

        let woggDirectDex = SyntheticBinaryBuilder.buildDex035(classes: [
            SyntheticDexClassSpec(
                descriptor: "Lcom/github/catvod/spider/WoGG;",
                methods: [
                    SyntheticDexMethodSpec(
                        name: "getKey",
                        constStrings: [
                            "https://wogg-direct.marco.test",
                            "Mozilla/5.0 (iPhone; MarcoWoggDirect/1.0)",
                        ]
                    ),
                ]
            ),
        ])
        let woggDirectJar = SyntheticBinaryBuilder.buildStoredZip(entries: [
            (name: "classes.dex", data: woggDirectDex),
        ])
        let extractedDirectCfg = try WoggPluginConfiguration.extract(from: woggDirectJar)
        XCTAssertEqual(extractedDirectCfg.origins, ["https://wogg-direct.marco.test"])
        XCTAssertEqual(extractedDirectCfg.userAgent, "Mozilla/5.0 (iPhone; MarcoWoggDirect/1.0)")

        // 5c. `NetdiskSearchSource` parses JSON share results into `mmshare://` episodes for Quark/UC/Aliyun/Baidu
        let panSite = CmsSite(
            key: "pansou_demo",
            name: "盘搜聚合",
            type: 3,
            api: "csp_PanSouGuard",
            ext: "https://pansou.marco.test/api/search"
        )
        XCTAssertTrue(NetdiskSearchSource.supports(panSite))
        XCTAssertEqual(panSite.capabilityStatus, CmsSite.statusOk)

        let panSouJson = """
        {
          "code": 0,
          "data": {
            "merged_by_type": {
              "quark": [
                {"note": "流浪地球2 夸克4K", "url": "https://pan.quark.cn/s/qk1234567890", "password": "8888"}
              ],
              "uc": [
                {"note": "流浪地球2 UC原画", "url": "https://drive.uc.cn/s/uc1234567890"}
              ],
              "aliyun": [
                {"note": "流浪地球2 阿里盘", "url": "https://www.alipan.com/s/ali1234567890"}
              ],
              "baidu": [
                {"note": "流浪地球2 百度盘", "url": "https://pan.baidu.com/s/1bd1234567890", "password": "abcd"}
              ]
            }
          }
        }
        """
        let netdiskSource = NetdiskSearchSource(requestFetcher: { _, _, _, _ in panSouJson })
        let shareResults = try await netdiskSource.search(site: panSite, keyword: "流浪地球2")
        XCTAssertEqual(shareResults.count, 4)

        let driveKeys = Set(shareResults.compactMap { $0.lines.first?.netdiskDriveKey })
        XCTAssertEqual(driveKeys, Set(["quark", "uc", "ali", "baidu"]))
        for video in shareResults {
            let epUrl = try XCTUnwrap(video.lines.first?.episodes.first?.url)
            XCTAssertTrue(epUrl.hasPrefix("mmshare://https://"), "Expected mmshare:// episode, got \(epUrl)")
        }
        let quarkEp = try XCTUnwrap(
            shareResults.first(where: { $0.lines.first?.netdiskDriveKey == "quark" })?.lines.first?.episodes.first?.url
        )
        XCTAssertTrue(quarkEp.contains("pwd=8888"))
        let baiduEp = try XCTUnwrap(
            shareResults.first(where: { $0.lines.first?.netdiskDriveKey == "baidu" })?.lines.first?.episodes.first?.url
        )
        XCTAssertTrue(baiduEp.contains("pwd=abcd"))

        // 5d. `MacCmsHtmlFallbackSource` parses `/vodshow/`, `/voddetail/`, and `player_aaaa` (`encrypt: 0` & `encrypt: 2`)
        let htmlSite = CmsSite(
            key: "czzy_html",
            name: "厂长资源",
            type: 3,
            api: "csp_Czzy",
            ext: "https://htmlvod.marco.test"
        )
        XCTAssertTrue(MacCmsHtmlFallbackSource.supports(htmlSite))
        XCTAssertEqual(htmlSite.capabilityStatus, CmsSite.statusOk)

        let homeHtml = """
        <html><body>
          <nav>
            <a href="/vodshow/1--------1---.html">电影</a>
            <a href="/vodshow/2--------1---.html">剧集</a>
          </nav>
          <div class="module-item">
            <a href="/voddetail/5501.html" title="深海浩劫">
              <img data-original="/uploads/5501.jpg" />
              <span class="module-item-note">HD国语</span>
            </a>
          </div>
        </body></html>
        """
        let detailHtml = """
        <html><body>
          <h1>深海浩劫</h1>
          <div class="video-info-content">一部关于深海钻井平台的惊险灾难电影。</div>
          <div class="module-tab-item"><span>蓝光专线</span></div>
          <div class="module-play-list-content">
            <a href="/vodplay/5501-1-1.html">第1集</a>
            <a href="/vodplay/5501-1-2.html">第2集</a>
          </div>
        </body></html>
        """
        let plainPlayHtml = """
        <script>var player_aaaa = {"flag":"play","encrypt":0,"url":"https://stream.marco.test/hls/ep1.m3u8"};</script>
        """
        let encTarget = "https://stream.marco.test/hls/ep2.m3u8?token=abc"
        let b64EncTarget = Data((encTarget.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? encTarget).utf8)
            .base64EncodedString()
        let encryptedPlayHtml = """
        <script>var player_aaaa = {"flag":"play","encrypt":2,"url":"\(b64EncTarget)"};</script>
        """

        let htmlSource = MacCmsHtmlFallbackSource(textFetcher: { url, _ in
            if url == "https://htmlvod.marco.test/" { return homeHtml }
            if url.contains("/vodshow/1-") { return homeHtml }
            if url == "https://htmlvod.marco.test/voddetail/5501.html" { return detailHtml }
            if url == "https://htmlvod.marco.test/vodplay/5501-1-1.html" { return plainPlayHtml }
            if url == "https://htmlvod.marco.test/vodplay/5501-1-2.html" { return encryptedPlayHtml }
            throw MarcoError.networkFailure("Unexpected \(url)")
        })
        let htmlHome = try await htmlSource.fetchHome(site: htmlSite)
        XCTAssertEqual(htmlHome.categories.map(\.name), ["电影", "剧集"])
        XCTAssertEqual(htmlHome.listing.videos.count, 1)
        XCTAssertEqual(htmlHome.listing.videos[0].title, "深海浩劫")
        XCTAssertEqual(htmlHome.listing.videos[0].poster, "https://htmlvod.marco.test/uploads/5501.jpg")

        let htmlCat = try await htmlSource.fetchCategory(site: htmlSite, categoryId: "1", page: 1)
        XCTAssertEqual(htmlCat.videos.first?.title, "深海浩劫")

        let htmlDetail = try await htmlSource.fetchDetail(site: htmlSite, video: htmlHome.listing.videos[0])
        XCTAssertEqual(htmlDetail.lines.count, 1)
        XCTAssertEqual(htmlDetail.lines[0].name, "蓝光专线")
        XCTAssertEqual(htmlDetail.lines[0].episodes.count, 2)
        XCTAssertTrue(htmlDetail.lines[0].episodes[0].url.hasPrefix("mmhtml://play?"))

        let resolvedPlain = try await htmlSource.resolvePlayUrl(
            site: htmlSite,
            episodeUrl: htmlDetail.lines[0].episodes[0].url
        )
        XCTAssertEqual(resolvedPlain?.url, "https://stream.marco.test/hls/ep1.m3u8")

        let resolvedEnc = try await htmlSource.resolvePlayUrl(
            site: htmlSite,
            episodeUrl: htmlDetail.lines[0].episodes[1].url
        )
        XCTAssertEqual(resolvedEnc?.url, encTarget)

        // 5e. `CmsSite.capabilityStatus`: arbitrary `csp_*` with valid `jar` -> `"ok"`, pure P2P `csp_Thunder` -> `"needs-jar"`
        let genericJarSite = CmsSite(
            key: "custom_spider",
            name: "自定义JAR站",
            type: 3,
            api: "csp_CustomUnknownSpider",
            jar: "https://jar.marco.test/spider.jar"
        )
        XCTAssertEqual(genericJarSite.capabilityStatus, CmsSite.statusOk)
        XCTAssertTrue(genericJarSite.supported)

        let thunderSite = CmsSite(
            key: "p2p_thunder",
            name: "迅雷P2P",
            type: 3,
            api: "csp_Thunder",
            jar: "https://jar.marco.test/spider.jar"
        )
        XCTAssertEqual(thunderSite.capabilityStatus, CmsSite.statusNeedsJar)
        XCTAssertFalse(thunderSite.supported)
        XCTAssertTrue(thunderSite.unsupportedReason.contains("P2P"))
    }

    // MARK: - 6. TransparentLogoValidator, StylizedTitleLogoService, CmsParser, MediaLibraryConnectors & TMDB Key

    func testTransparentLogoValidatorStylizedLogoCmsParserMediaLibraryAndTmdbKey() async throws {
        #if canImport(CoreGraphics) && canImport(ImageIO)
        // 6a. `TransparentLogoValidator.validate(imageData:strict:true)` 5-case pixel-level verification
        // 1. Valid wide transparent PNG (400x120 canvas, centered 300x80 wordmark -> ratio 0.50, width 300 >= 220, aspect 3.75)
        let validLogoPng = try makeSyntheticRgbaPng(
            width: 400,
            height: 120,
            opaqueRects: [(x: 50, y: 20, w: 300, h: 80)]
        )
        let validResult = TransparentLogoValidator.validate(imageData: validLogoPng, strict: true)
        XCTAssertTrue(validResult.isValid, "Expected valid wide logo, got \(validResult.reason)")
        XCTAssertEqual(validResult.trimmedWidth, 300)
        XCTAssertEqual(validResult.trimmedHeight, 80)
        XCTAssertEqual(validResult.transparentRatio, 0.5, accuracy: 0.01)
        XCTAssertEqual(validResult.trimmedAspectRatio, 3.75, accuracy: 0.01)

        let trimmedPng = try XCTUnwrap(
            TransparentLogoValidator.trimAndEncodePng(imageData: validLogoPng, validation: validResult)
        )
        XCTAssertEqual(Array(trimmedPng.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let trimmedSource = try XCTUnwrap(CGImageSourceCreateWithData(trimmedPng as CFData, nil))
        let trimmedImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(trimmedSource, 0, nil))
        XCTAssertEqual(trimmedImage.width, 304) // 300 + 2px padding on both sides
        XCTAssertEqual(trimmedImage.height, 84) // 80 + 2px padding on both sides

        // 2. Opaque solid rectangle PNG (corners opaque) -> invalid
        let opaquePng = try makeSyntheticRgbaPng(
            width: 400,
            height: 120,
            opaqueRects: [(x: 0, y: 0, w: 400, h: 120)]
        )
        let opaqueResult = TransparentLogoValidator.validate(imageData: opaquePng, strict: true)
        XCTAssertFalse(opaqueResult.isValid)
        XCTAssertEqual(opaqueResult.reason, "opaque-corner-pixel")

        // 3. Narrow square PNG (trimmed 240x240, aspect 1.0 < 1.05) -> invalid
        let squarePng = try makeSyntheticRgbaPng(
            width: 400,
            height: 400,
            opaqueRects: [(x: 80, y: 80, w: 240, h: 240)]
        )
        let squareResult = TransparentLogoValidator.validate(imageData: squarePng, strict: true)
        XCTAssertFalse(squareResult.isValid)
        XCTAssertEqual(squareResult.reason, "trimmed-aspect-out-of-range")

        // 4. Tiny logo (trimmed width 120 < 220) -> invalid
        let tinyPng = try makeSyntheticRgbaPng(
            width: 300,
            height: 100,
            opaqueRects: [(x: 90, y: 30, w: 120, h: 40)]
        )
        let tinyResult = TransparentLogoValidator.validate(imageData: tinyPng, strict: true)
        XCTAssertFalse(tinyResult.isValid)
        XCTAssertEqual(tinyResult.reason, "trimmed-width-too-small")

        // 5. Nearly empty PNG (transparent ratio 0.975 > 0.97) -> invalid
        let emptyPng = try makeSyntheticRgbaPng(
            width: 600,
            height: 200,
            opaqueRects: [(x: 150, y: 95, w: 300, h: 10)]
        )
        let emptyResult = TransparentLogoValidator.validate(imageData: emptyPng, strict: true)
        XCTAssertFalse(emptyResult.isValid)
        XCTAssertEqual(emptyResult.reason, "transparent-ratio-out-of-range")

        // 6b. `StylizedTitleLogoService.resolveLogo` Tier 1 direct + strict privacy isolation
        let logoCacheDir = tempRoot.appendingPathComponent("LogoCache", isDirectory: true)
        let logoService = StylizedTitleLogoService(cacheDirectory: logoCacheDir)
        let requestedUrls = LockedBox<[String]>([])
        V3CompatMockURLProtocol.setHandler { req in
            let url = try XCTUnwrap(req.url)
            requestedUrls.withLock { $0.append(url.absoluteString) }
            if url.absoluteString.hasPrefix("https://cdn.marco.test/logos/") {
                let resp = try Self.makeHttpResponse(url: url, headers: ["Content-Type": "image/png"])
                return (resp, validLogoPng)
            }
            throw URLError(.fileDoesNotExist)
        }
        let mockSession = makeMockSession()

        // Public Tier 1 direct logo writes disk cache
        let publicVideo = CmsVideo(
            id: "pub_1",
            title: "三体",
            year: "2023",
            logoUrl: "https://cdn.marco.test/logos/public_santi.png"
        )
        let resolvedPub = await logoService.resolveLogo(
            for: publicVideo,
            isPrivate: false,
            session: mockSession
        )
        XCTAssertEqual(resolvedPub?.tier, 1)
        XCTAssertEqual(resolvedPub?.sourceUrl, "https://cdn.marco.test/logos/public_santi.png")
        let publicDiskFiles = (try? FileManager.default.contentsOfDirectory(atPath: logoCacheDir.path)) ?? []
        XCTAssertFalse(publicDiskFiles.isEmpty)

        // Private space Tier 1 direct logo: cached in memory ONLY, ZERO disk writes, cleared by purgePrivateMemoryCache()
        let privCacheDir = tempRoot.appendingPathComponent("PrivateLogoCache", isDirectory: true)
        let privLogoService = StylizedTitleLogoService(cacheDirectory: privCacheDir)
        let privDirectVideo = CmsVideo(
            id: "priv_1",
            title: "私密直链影片",
            year: "2024",
            logoUrl: "https://cdn.marco.test/logos/private_direct.png"
        )
        let resolvedPrivDirect = await privLogoService.resolveLogo(
            for: privDirectVideo,
            tmdbApiKey: "demo_tmdb_key",
            isPrivate: true,
            session: mockSession
        )
        XCTAssertEqual(resolvedPrivDirect?.tier, 1)
        XCTAssertNotNil(privLogoService.cachedLogo(for: privDirectVideo, isPrivate: true))
        XCTAssertNil(privLogoService.cachedLogo(for: privDirectVideo, isPrivate: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: privCacheDir.path))

        privLogoService.purgePrivateMemoryCache()
        XCTAssertNil(privLogoService.cachedLogo(for: privDirectVideo, isPrivate: true))

        // Private space WITHOUT direct logoUrl MUST NEVER query TMDB or Bing
        requestedUrls.withLock { $0.removeAll() }
        let privNoDirectVideo = CmsVideo(id: "priv_2", title: "私密无图剧集", year: "2024")
        let resolvedPrivMissing = await privLogoService.resolveLogo(
            for: privNoDirectVideo,
            tmdbApiKey: "demo_tmdb_key",
            isPrivate: true,
            session: mockSession
        )
        XCTAssertNil(resolvedPrivMissing)
        XCTAssertTrue(requestedUrls.value.isEmpty, "Private space must never call external TMDB/Bing APIs")

        // Bing Tier 3 anti-spam & film title relevance filtering
        let bingSampleHtml = """
        <a m="{&quot;murl&quot;:&quot;https://cdn.marco.test/horizon_edu_logo.png&quot;,&quot;t&quot;:&quot;HORIZON 地平线教育培训 LOGO&quot;,&quot;desc&quot;:&quot;教育培训机构品牌标识&quot;}"></a>
        <a m="{&quot;murl&quot;:&quot;https://cdn.marco.test/interstellar_clearlogo.png&quot;,&quot;t&quot;:&quot;星际穿越 电影 透明 clearlogo&quot;,&quot;desc&quot;:&quot;科幻电影片名透明PNG&quot;}"></a>
        """
        let filteredForHorizon = StylizedTitleLogoService.parseBingTransparentLogoCandidates(
            html: bingSampleHtml,
            targetTitle: "星际地平线：远航纪元"
        )
        XCTAssertTrue(
            filteredForHorizon.isEmpty,
            "Corporate/education spam logos must be rejected by Bing clearlogo relevance filter"
        )
        let filteredForInterstellar = StylizedTitleLogoService.parseBingTransparentLogoCandidates(
            html: bingSampleHtml,
            targetTitle: "星际穿越"
        )
        XCTAssertEqual(filteredForInterstellar, ["https://cdn.marco.test/interstellar_clearlogo.png"])
        #endif

        // 6c. `CmsParser.parseListing` extracts `vod_pic_slide` -> `backdropUrl` & `vod_logo` -> `logoUrl` (JSON & XML)
        let jsonListingRaw = """
        {
          "page": 1,
          "pagecount": 1,
          "list": [
            {
              "vod_id": "201",
              "vod_name": "沙丘2",
              "vod_pic": "https://cdn.marco.test/dune_poster.jpg",
              "vod_pic_slide": "https://cdn.marco.test/dune_backdrop.jpg",
              "vod_logo": "https://cdn.marco.test/dune_logo.png"
            }
          ]
        }
        """
        let parsedJsonListing = try CmsParser.parseListing(jsonListingRaw)
        XCTAssertEqual(parsedJsonListing.videos.count, 1)
        XCTAssertEqual(parsedJsonListing.videos[0].backdropUrl, "https://cdn.marco.test/dune_backdrop.jpg")
        XCTAssertEqual(parsedJsonListing.videos[0].logoUrl, "https://cdn.marco.test/dune_logo.png")

        let xmlListingRaw = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="5.1"><list page="1" pagecount="1">
          <video>
            <id>202</id>
            <name><![CDATA[奥本海默]]></name>
            <pic><![CDATA[https://cdn.marco.test/opp_poster.jpg]]></pic>
            <vod_pic_slide><![CDATA[https://cdn.marco.test/opp_slide.jpg]]></vod_pic_slide>
            <vod_logo><![CDATA[https://cdn.marco.test/opp_logo.png]]></vod_logo>
          </video>
        </list></rss>
        """
        let parsedXmlListing = try CmsParser.parseListing(xmlListingRaw)
        XCTAssertEqual(parsedXmlListing.videos.count, 1)
        XCTAssertEqual(parsedXmlListing.videos[0].backdropUrl, "https://cdn.marco.test/opp_slide.jpg")
        XCTAssertEqual(parsedXmlListing.videos[0].logoUrl, "https://cdn.marco.test/opp_logo.png")

        // 6d. `MediaLibraryConnectors` Emby & Plex `backdropUrl` + `logoUrl` extraction
        let storageDir = tempRoot.appendingPathComponent("Storage", isDirectory: true)
        let storage = IOSStorageManager(storageDirectory: storageDir, keychain: InMemoryKeychainStore())
        storage.upsertEmbyAccount(
            EmbyAccount(
                key: "emby_home",
                label: "客厅 Emby",
                baseUrl: "https://emby.marco.test:8096",
                username: "alice",
                userId: "u100",
                accessToken: "tok_emby_secret"
            )
        )
        let plexAcc = MediaLibraryAccount(
            kind: .plex,
            key: "plex_home",
            label: "客厅 Plex",
            baseUrl: "https://plex.marco.test:32400"
        )
        storage.upsertMediaLibraryAccount(plexAcc)
        try storage.setMediaLibrarySecret("tok_plex_secret", for: plexAcc)

        V3CompatMockURLProtocol.setHandler { req in
            let url = try XCTUnwrap(req.url)
            if url.host == "emby.marco.test" && url.path == "/Users/u100/Items" {
                let body = """
                {
                  "TotalRecordCount": 1,
                  "Items": [
                    {
                      "Id": "item_emby_1",
                      "Name": "银翼杀手2049",
                      "Type": "Movie",
                      "ProductionYear": 2017,
                      "ImageTags": {"Primary": "p1", "Logo": "lg1"},
                      "BackdropImageTags": ["bd1"]
                    }
                  ]
                }
                """
                return (try Self.makeHttpResponse(url: url), Data(body.utf8))
            }
            if url.host == "plex.marco.test" && url.path == "/library/sections/1/all" {
                let body = """
                {
                  "MediaContainer": {
                    "Metadata": [
                      {
                        "ratingKey": "42",
                        "title": "盗梦空间",
                        "type": "movie",
                        "year": 2010,
                        "thumb": "/library/metadata/42/thumb/1",
                        "art": "/library/metadata/42/art/2",
                        "Image": [{"type": "clearLogo", "url": "/library/metadata/42/clearLogo/3"}]
                      }
                    ]
                  }
                }
                """
                return (try Self.makeHttpResponse(url: url), Data(body.utf8))
            }
            throw URLError(.badURL)
        }
        let mediaSession = makeMockSession()

        let embySite = CmsSite(key: "emby_home", name: "Emby", type: 3, api: "\(ExternalMediaLibraryDispatcher.embyPrefix)emby_home")
        let embyListing = try await ExternalMediaLibraryDispatcher.list(
            site: embySite,
            categoryId: "lib1",
            query: "",
            page: 1,
            storage: storage,
            session: mediaSession
        )
        XCTAssertEqual(embyListing.videos.count, 1)
        XCTAssertTrue(embyListing.videos[0].backdropUrl.contains("/Items/item_emby_1/Images/Backdrop"))
        XCTAssertTrue(embyListing.videos[0].backdropUrl.contains("api_key=tok_emby_secret"))
        XCTAssertTrue(embyListing.videos[0].logoUrl.contains("/Items/item_emby_1/Images/Logo"))
        XCTAssertTrue(embyListing.videos[0].logoUrl.contains("api_key=tok_emby_secret"))

        let plexSite = CmsSite(key: "plex_home", name: "Plex", type: 3, api: "\(ExternalMediaLibraryDispatcher.plexPrefix)plex_home")
        let plexListing = try await ExternalMediaLibraryDispatcher.list(
            site: plexSite,
            categoryId: "1",
            query: "",
            page: 1,
            storage: storage,
            session: mediaSession
        )
        XCTAssertEqual(plexListing.videos.count, 1)
        XCTAssertEqual(
            plexListing.videos[0].backdropUrl,
            "https://plex.marco.test:32400/library/metadata/42/art/2?X-Plex-Token=tok_plex_secret"
        )
        XCTAssertEqual(
            plexListing.videos[0].logoUrl,
            "https://plex.marco.test:32400/library/metadata/42/clearLogo/3?X-Plex-Token=tok_plex_secret"
        )

        // 6e. `IOSStorageManager.tmdbApiKey()` / `saveTmdbApiKey(_:)` roundtrip & clear
        XCTAssertEqual(storage.tmdbApiKey(), "")
        XCTAssertFalse(storage.hasTmdbApiKey)
        storage.saveTmdbApiKey("  tmdb_personal_key_080  ")
        XCTAssertEqual(storage.tmdbApiKey(), "tmdb_personal_key_080")
        XCTAssertTrue(storage.hasTmdbApiKey)
        storage.saveTmdbApiKey("   ")
        XCTAssertEqual(storage.tmdbApiKey(), "")
        XCTAssertFalse(storage.hasTmdbApiKey)
    }

    // MARK: - 7. 4-Tier EpisodeScraperService Stills & Metadata

    func testEpisodeScraperServiceFourTierStillsAndMetadata() async throws {
        let mockSession = makeMockSession()

        // 7a. Tier 1 TMDB: `/3/search/tv` + `/3/tv/{id}/season/1` -> `https://image.tmdb.org/t/p/w780/...`
        V3CompatMockURLProtocol.setHandler { req in
            let url = try XCTUnwrap(req.url)
            if url.host == "api.themoviedb.org" && url.path == "/3/search/tv" {
                let body = """
                {
                  "results": [
                    {
                      "id": 95557,
                      "name": "三体",
                      "original_name": "三体",
                      "first_air_date": "2023-01-15",
                      "popularity": 88.5
                    }
                  ]
                }
                """
                return (try Self.makeHttpResponse(url: url), Data(body.utf8))
            }
            if url.host == "api.themoviedb.org" && url.path == "/3/tv/95557/season/1" {
                let body = """
                {
                  "episodes": [
                    {
                      "episode_number": 1,
                      "name": "科学边界",
                      "overview": "基础物理实验室接连出现异常。",
                      "still_path": "/santi_ep1.jpg",
                      "air_date": "2023-01-15",
                      "runtime": 45,
                      "vote_average": 8.6
                    },
                    {
                      "episode_number": 2,
                      "name": "射手与农场主",
                      "overview": "汪淼眼前浮现倒计时。",
                      "still_path": "/santi_ep2.jpg",
                      "air_date": "2023-01-15",
                      "runtime": 46,
                      "vote_average": 8.8
                    }
                  ]
                }
                """
                return (try Self.makeHttpResponse(url: url), Data(body.utf8))
            }
            throw URLError(.badURL)
        }

        let tmdbStills = await EpisodeScraperService.fetchEpisodeStills(
            title: "三体",
            count: 2,
            year: "2023",
            tmdbApiKey: "user_tmdb_key",
            season: 1,
            session: mockSession
        )
        XCTAssertEqual(
            tmdbStills,
            [
                "https://image.tmdb.org/t/p/w780/santi_ep1.jpg",
                "https://image.tmdb.org/t/p/w780/santi_ep2.jpg",
            ]
        )

        let tmdbMeta = await EpisodeScraperService.fetchTmdbSeasonEpisodes(
            title: "三体",
            season: 1,
            year: "2023",
            tmdbApiKey: "user_tmdb_key",
            session: mockSession
        )
        XCTAssertEqual(tmdbMeta[1]?.title, "科学边界")
        XCTAssertEqual(tmdbMeta[1]?.stillUrl, "https://image.tmdb.org/t/p/w780/santi_ep1.jpg")
        XCTAssertEqual(tmdbMeta[2]?.runtimeMinutes, 46)

        // 7b. Tier 2 Bilibili: verifies `buvid3` Cookie + extracts `ep["cover"]` from BOTH search `eps` AND `/pgc/view/web/season`
        let biliCookies = LockedBox<[String]>([])
        V3CompatMockURLProtocol.setHandler { req in
            let url = try XCTUnwrap(req.url)
            if url.host == "api.bilibili.com" {
                let cookie = req.value(forHTTPHeaderField: "Cookie") ?? ""
                biliCookies.withLock { $0.append(cookie) }
                if url.path == "/x/web-interface/search/type" {
                    let body = """
                    {
                      "code": 0,
                      "data": {
                        "result": [
                          {
                            "season_id": 44012,
                            "title": "<em>灵笼</em>",
                            "eps": [
                              {"title": "1", "long_title": "第一话", "cover": "http://i0.hdslb.com/bfs/archive/linglong_ep1.jpg"},
                              {"title": "2", "long_title": "第二话", "cover": "https://i1.hdslb.com/bfs/archive/linglong_ep2.jpg"}
                            ]
                          }
                        ]
                      }
                    }
                    """
                    return (try Self.makeHttpResponse(url: url), Data(body.utf8))
                }
            }
            return (try Self.makeHttpResponse(url: url, statusCode: 404), Data())
        }
        let biliInlineStills = await EpisodeScraperService.fetchEpisodeStills(
            title: "灵笼",
            count: 2,
            tmdbApiKey: "",
            season: 1,
            session: mockSession
        )
        XCTAssertEqual(
            biliInlineStills,
            [
                "https://i0.hdslb.com/bfs/archive/linglong_ep1.jpg",
                "https://i1.hdslb.com/bfs/archive/linglong_ep2.jpg",
            ]
        )
        XCTAssertFalse(biliCookies.value.isEmpty)
        XCTAssertTrue(
            biliCookies.value.allSatisfy { $0 == "buvid3=MARCOMOVIE-IOS-CLIENT-BUVID3-INFOC;" }
        )

        // Tier 2b: search `eps` lacks covers -> falls through to `/pgc/view/web/season`
        let seasonEndpointHit = LockedBox<Bool>(false)
        let seasonCookieValue = LockedBox<String>("")
        V3CompatMockURLProtocol.setHandler { req in
            let url = try XCTUnwrap(req.url)
            if url.host == "api.bilibili.com" && url.path == "/x/web-interface/search/type" {
                let body = """
                {
                  "code": 0,
                  "data": {
                    "result": [
                      {
                        "season_id": 44013,
                        "title": "凡人修仙传",
                        "eps": [
                          {"title": "1", "long_title": "初入江湖", "cover": ""}
                        ]
                      }
                    ]
                  }
                }
                """
                return (try Self.makeHttpResponse(url: url), Data(body.utf8))
            }
            if url.host == "api.bilibili.com" && url.path == "/pgc/view/web/season" {
                seasonEndpointHit.withLock { $0 = true }
                seasonCookieValue.withLock { $0 = req.value(forHTTPHeaderField: "Cookie") ?? "" }
                let body = """
                {
                  "code": 0,
                  "result": {
                    "episodes": [
                      {"title": "1", "long_title": "七玄门", "cover": "https://i2.hdslb.com/bfs/archive/fanren_ep1.jpg", "duration": 1200000},
                      {"title": "2", "long_title": "墨大夫", "cover": "https://i2.hdslb.com/bfs/archive/fanren_ep2.jpg", "duration": 1260000}
                    ]
                  }
                }
                """
                return (try Self.makeHttpResponse(url: url), Data(body.utf8))
            }
            return (try Self.makeHttpResponse(url: url, statusCode: 404), Data())
        }
        let biliSeasonStills = await EpisodeScraperService.fetchEpisodeStills(
            title: "凡人修仙传",
            count: 2,
            tmdbApiKey: "",
            season: 1,
            session: mockSession
        )
        XCTAssertTrue(seasonEndpointHit.value)
        XCTAssertEqual(seasonCookieValue.value, "buvid3=MARCOMOVIE-IOS-CLIENT-BUVID3-INFOC;")
        XCTAssertEqual(
            biliSeasonStills,
            [
                "https://i2.hdslb.com/bfs/archive/fanren_ep1.jpg",
                "https://i2.hdslb.com/bfs/archive/fanren_ep2.jpg",
            ]
        )

        // 7c. Tier 3 Douban official stills (`parseDoubanOfficialStills` + `/rexxar/api/v2/tv/{id}/photos?type=S` + `bid=` & subject `Referer`)
        let doubanPhotosJson = """
        {
          "photos": [
            {
              "image": {
                "large": {"url": "http://img1.doubanio.com/view/photo/l/public/p1001.jpg", "width": 1920, "height": 1080}
              }
            },
            {
              "image": {
                "large": {"url": "https://img2.doubanio.com/view/photo/l/public/p_portrait.jpg", "width": 600, "height": 900}
              }
            },
            {
              "image": {
                "large": {"url": "https://img2.doubanio.com/view/photo/l/public/p1002.jpg", "width": 1280, "height": 720}
              }
            }
          ]
        }
        """
        let parsedDoubanDirect = EpisodeScraperService.parseDoubanOfficialStills(
            data: Data(doubanPhotosJson.utf8),
            count: 10
        )
        XCTAssertEqual(
            parsedDoubanDirect,
            [
                "https://img1.doubanio.com/view/photo/l/public/p1001.jpg",
                "https://img2.doubanio.com/view/photo/l/public/p1002.jpg",
            ]
        )

        let doubanPhotosCookie = LockedBox<String>("")
        let doubanPhotosReferer = LockedBox<String>("")
        V3CompatMockURLProtocol.setHandler { req in
            let url = try XCTUnwrap(req.url)
            if url.host == "api.bilibili.com" {
                return (try Self.makeHttpResponse(url: url), Data(#"{"code":0,"data":{"result":[]}}"#.utf8))
            }
            if url.host == "m.douban.com" && url.path == "/rexxar/api/v2/search/weixin" {
                let body = """
                {
                  "subjects": {
                    "items": [
                      {
                        "target_type": "tv",
                        "target": {
                          "id": "35426925",
                          "title": "漫长的季节",
                          "year": "2023",
                          "rating": {"value": 9.4}
                        }
                      }
                    ]
                  }
                }
                """
                return (try Self.makeHttpResponse(url: url), Data(body.utf8))
            }
            if url.host == "m.douban.com" && url.path == "/rexxar/api/v2/tv/35426925/photos" {
                doubanPhotosCookie.withLock { $0 = req.value(forHTTPHeaderField: "Cookie") ?? "" }
                doubanPhotosReferer.withLock { $0 = req.value(forHTTPHeaderField: "Referer") ?? "" }
                return (try Self.makeHttpResponse(url: url), Data(doubanPhotosJson.utf8))
            }
            return (try Self.makeHttpResponse(url: url, statusCode: 404), Data())
        }
        let doubanTierStills = await EpisodeScraperService.fetchEpisodeStills(
            title: "漫长的季节",
            count: 2,
            year: "2023",
            tmdbApiKey: "",
            season: 1,
            session: mockSession
        )
        XCTAssertEqual(
            doubanTierStills,
            [
                "https://img1.doubanio.com/view/photo/l/public/p1001.jpg",
                "https://img2.doubanio.com/view/photo/l/public/p1002.jpg",
            ]
        )
        XCTAssertTrue(doubanPhotosCookie.value.hasPrefix("bid="))
        XCTAssertEqual(doubanPhotosReferer.value, "https://m.douban.com/movie/subject/35426925/")

        // 7d. V17 Zero-hallucination stills: `parseBingWidescreenStills` parser remains intact,
        //     while `fetchEpisodeStills` no longer queries Bing when authoritative TMDB/Bilibili/Douban sources miss.
        let bingHtml = """
        <div class="dg_u">
          <a class="iusc" m='{"turl":"https://tse1-mm.cn.bing.net/th/id/OIP-C.wideLandscape01HaEK?pid=ImgRaw"}'></a>
          <a class="iusc" m='{"turl":"https://tse1-mm.cn.bing.net/th/id/OIP-C.portraitBad01HaK7?pid=ImgRaw"}'></a>
          <a class="iusc" m='{"turl":"https://tse1-mm.cn.bing.net/th/id/OIP-C.portraitBad02HaL9?pid=ImgRaw"}'></a>
          <a class="iusc" m='{"turl":"https://tse1-mm.cn.bing.net/th/id/R-C.wideRender02AbCdEf?pid=ImgRaw"}'></a>
        </div>
        """
        let parsedBingDirect = EpisodeScraperService.parseBingWidescreenStills(html: bingHtml, count: 10)
        XCTAssertEqual(
            parsedBingDirect,
            [
                "https://tse1-mm.cn.bing.net/th/id/OIP-C.wideLandscape01HaEK?w=640&h=360&c=7&r=0&o=5&pid=1.7",
                "https://tse1-mm.cn.bing.net/th/id/R-C.wideRender02AbCdEf?w=640&h=360&c=7&r=0&o=5&pid=1.7",
            ]
        )

        let bingStillHits = LockedBox<Int>(0)
        V3CompatMockURLProtocol.setHandler { req in
            let url = try XCTUnwrap(req.url)
            if url.host == "api.bilibili.com" {
                return (try Self.makeHttpResponse(url: url), Data(#"{"code":0,"data":{"result":[]}}"#.utf8))
            }
            if url.host == "m.douban.com" {
                return (try Self.makeHttpResponse(url: url), Data(#"{"subjects":{"items":[]}}"#.utf8))
            }
            if url.host == "cn.bing.com" {
                bingStillHits.withLock { $0 += 1 }
                return (
                    try Self.makeHttpResponse(url: url, headers: ["Content-Type": "text/html; charset=utf-8"]),
                    Data(bingHtml.utf8)
                )
            }
            return (try Self.makeHttpResponse(url: url, statusCode: 404), Data())
        }
        let missingAuthoritativeStills = await EpisodeScraperService.fetchEpisodeStills(
            title: "繁花",
            count: 2,
            year: "2023",
            tmdbApiKey: "",
            season: 1,
            session: mockSession
        )
        XCTAssertTrue(
            missingAuthoritativeStills.isEmpty,
            "V17 fetchEpisodeStills must return [] (zero hallucination) when authoritative sources miss"
        )
        XCTAssertEqual(
            bingStillHits.value,
            0,
            "V17 fetchEpisodeStills must NOT query cn.bing.com for episode stills"
        )
    }
}
