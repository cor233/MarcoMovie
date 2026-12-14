// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// V19 Comprehensive Core Verification Suite:
// 1. Dolby Vision (MKV/MP4) Bitstream RPU Probe & libplacebo-Grade EDR Color Matrix Math
// 2. Subtitle ASS/HTML Markup Stripping & AI Sliding-Window Prioritized Batch Refinement
// 3. ClearLogo 4-Char 之/的 Equivalence, Zero-VPN Douban Fast Metadata Bridge (aka + originalTitle),
//    Domestic High-Score Calligraphy Empty-OCR Bypass vs Conflict Rejection & Dual-Channel Vision Scheduler

import CryptoKit
import Foundation
import XCTest
@testable import MarcoIOSCore
#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

// MARK: - Isolated Thread-Safe Test Utilities

private final class V19LockedBox<T>: @unchecked Sendable {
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

private final class V19MockURLProtocol: URLProtocol, @unchecked Sendable {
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

        static func binary(
            _ data: Data,
            statusCode: Int = 200,
            headers: [String: String] = [:]
        ) -> MockResponse {
            MockResponse(statusCode: statusCode, headers: headers, body: data)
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

/// MSB-first bitstream writer matching Dolby Vision RPU syntax (`ETSI GS CCM 001` / `dovi_tool`).
private struct V19BitWriter {
    private(set) var bytes: [UInt8] = []
    private var currentByte: UInt8 = 0
    private var bitCount: Int = 0

    mutating func writeBit(_ bit: Bool) {
        currentByte = (currentByte << 1) | (bit ? 1 : 0)
        bitCount += 1
        if bitCount == 8 {
            bytes.append(currentByte)
            currentByte = 0
            bitCount = 0
        }
    }

    mutating func writeUInt(_ value: UInt64, bits: Int) {
        guard bits > 0 else { return }
        for shift in stride(from: bits - 1, through: 0, by: -1) {
            writeBit(((value >> UInt64(shift)) & 1) != 0)
        }
    }

    mutating func writeInt16(_ value: Int16) {
        writeUInt(UInt64(UInt16(bitPattern: value)), bits: 16)
    }

    mutating func writeUInt32(_ value: UInt32) {
        writeUInt(UInt64(value), bits: 32)
    }

    mutating func writeUE(_ value: Int) {
        let codeNum = UInt64(max(0, value)) + 1
        var leadingZeros = 0
        var tmp = codeNum
        while tmp > 1 {
            tmp >>= 1
            leadingZeros += 1
        }
        for _ in 0..<leadingZeros {
            writeBit(false)
        }
        writeUInt(codeNum, bits: leadingZeros + 1)
    }

    mutating func finishBytes() -> [UInt8] {
        if bitCount > 0 {
            bytes.append(currentByte << (8 - bitCount))
            currentByte = 0
            bitCount = 0
        }
        return bytes
    }
}

// MARK: - V19 Test Case

final class V19DolbyVisionSubtitlesAiButtonAndHeroClearLogoTests: XCTestCase {

    override func tearDown() {
        V19MockURLProtocol.reset()
        DolbyVisionStreamProbe.shared.clearCache()
        StylizedTitleLogoService.clearDoubanFastMetadataCache()
        super.tearDown()
    }

    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [V19MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    private func makeDvcC24Bytes(
        profile: Int,
        level: Int = 6,
        rpuPresent: Bool = true,
        elPresent: Bool = false,
        blPresent: Bool = true,
        blCompatId: Int = 0
    ) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 24)
        bytes[0] = 1 // dv_version_major
        bytes[1] = 0 // dv_version_minor
        let packed16: UInt16 = (UInt16(profile & 0x7F) << 9)
            | (UInt16(level & 0x3F) << 3)
            | (rpuPresent ? 0x04 : 0)
            | (elPresent ? 0x02 : 0)
            | (blPresent ? 0x01 : 0)
        bytes[2] = UInt8((packed16 >> 8) & 0xFF)
        bytes[3] = UInt8(packed16 & 0xFF)
        bytes[4] = UInt8((blCompatId & 0x0F) << 4)
        return bytes
    }

    private func wrapMp4Box(fourCC: String, payload: [UInt8]) -> [UInt8] {
        let total = UInt32(8 + payload.count)
        var out: [UInt8] = [
            UInt8((total >> 24) & 0xFF),
            UInt8((total >> 16) & 0xFF),
            UInt8((total >> 8) & 0xFF),
            UInt8(total & 0xFF),
        ]
        out.append(contentsOf: Array(fourCC.utf8.prefix(4)))
        out.append(contentsOf: payload)
        return out
    }

    private func insertEmulationPreventionBytes(_ rbsp: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(rbsp.count + 8)
        var zeroCount = 0
        for b in rbsp {
            if zeroCount == 2 && b <= 0x03 {
                out.append(0x03)
                zeroCount = 0
            }
            out.append(b)
            zeroCount = (b == 0x00) ? (zeroCount + 1) : 0
        }
        return out
    }

    private func buildSyntheticHevcProfile5RpuAnnexB(
        includeUncompressedDmData: Bool,
        yccCoefs: [Int16] = [8192, 0, 706, 8192, -1414, -463, 8192, 1191, 375],
        yccOffsets: [UInt32] = [0, 134_217_728, 134_217_728],
        rgbToLmsCoefs: [Int16] = [16384, 0, 0, 0, 16384, 0, 0, 0, 16384]
    ) -> [UInt8] {
        var writer = V19BitWriter()
        writer.writeUInt(2, bits: 6)    // rpu_type = 2
        writer.writeUInt(18, bits: 11)  // rpu_format = 18 ((rpuFormat & 0x700) == 0)
        writer.writeUInt(0, bits: 4)    // vdr_rpu_profile = 0 (Profile 5 with fullRange + disableResidual)
        writer.writeUInt(0, bits: 4)    // vdr_rpu_level = 0
        writer.writeBit(true)           // vdr_seq_info_present_flag = 1
        writer.writeBit(false)          // chroma_resampling_explicit_filter_flag = 0
        writer.writeUInt(0, bits: 2)    // coefficient_data_type = 0
        writer.writeUE(14)              // coefficient_log2_denom = 14
        writer.writeUInt(1, bits: 2)    // vdr_rpu_normalized_idc = 1
        writer.writeBit(true)           // bl_video_full_range_flag = 1
        writer.writeUE(2)               // bl_bit_depth_minus8 = 2 (10-bit)
        writer.writeUE(2)               // el_bit_depth_minus8 = 2 (10-bit)
        writer.writeUE(4)               // vdr_bit_depth_minus8 = 4 (12-bit)
        writer.writeBit(false)          // spatial_resampling_filter_flag
        writer.writeUInt(0, bits: 3)    // reserved_zero_3bits
        writer.writeBit(false)          // el_spatial_resampling_filter_flag
        writer.writeBit(true)           // disable_residual_flag = 1
        writer.writeBit(includeUncompressedDmData) // vdr_dm_metadata_present_flag
        writer.writeBit(true)           // use_prev_vdr_rpu_flag = 1
        writer.writeUE(0)               // prev_vdr_rpu_id = 0

        if includeUncompressedDmData {
            writer.writeUE(0) // affected_dm_metadata_id
            writer.writeUE(0) // current_dm_metadata_id (matches affected -> uncompressed)
            writer.writeUE(1) // scene_refresh_flag
            for c in yccCoefs { writer.writeInt16(c) }
            for o in yccOffsets { writer.writeUInt32(o) }
            for c in rgbToLmsCoefs { writer.writeInt16(c) }
            writer.writeUInt(65535, bits: 16) // signal_eotf
            writer.writeUInt(0, bits: 16)     // signal_eotf_param0
            writer.writeUInt(0, bits: 16)     // signal_eotf_param1
            writer.writeUInt32(0)             // signal_eotf_param2
            writer.writeUInt(12, bits: 5)     // signal_bit_depth = 12
            writer.writeUInt(2, bits: 2)      // signal_color_space = 2 (IPT-PQ-C2)
            writer.writeUInt(0, bits: 2)      // signal_chroma_format
            writer.writeUInt(1, bits: 2)      // signal_full_range_flag
        }
        writer.writeUInt32(0x12345678) // RPU CRC32 trailer
        writer.writeUInt(0x80, bits: 8) // RPU trailing stop byte

        let rbsp = writer.finishBytes()
        let escaped = insertEmulationPreventionBytes(rbsp)
        // Annex-B start code + HEVC NAL_UNSPEC62 header (type 62 << 1 = 0x7C, temporal_id_plus1 = 0x01) + rpu_nal_prefix = 0x19 (25)
        return [0x00, 0x00, 0x01, 0x7C, 0x01, 0x19] + escaped
    }

    // MARK: - 1. Dolby Vision Matrix & Bitstream Probe Tests

    func testDolbyVisionProfile5DefaultMatricesHaveUnitRowSumsAndLibplaceboParity() {
        let def = DolbyVisionColorMatrices.profile5Default
        XCTAssertEqual(def.yccToRgbMatrix.count, 9)
        XCTAssertEqual(def.yccToRgbOffset.count, 3)
        XCTAssertEqual(def.rgbToLmsMatrix.count, 9)
        XCTAssertEqual(def.lmsToBt2020Matrix.count, 9)

        // Exact dovi_tool Profile5::dm_data() ycc_to_rgb coefficients (IPT-PQ-C2 -> LMS')
        XCTAssertEqual(def.yccToRgbMatrix[0], 1.0, accuracy: 1e-4)
        XCTAssertEqual(def.yccToRgbMatrix[1], Float(799) / 8192.0, accuracy: 1e-4)
        XCTAssertEqual(def.yccToRgbMatrix[2], Float(1681) / 8192.0, accuracy: 1e-4)
        XCTAssertEqual(def.yccToRgbMatrix[4], Float(-933) / 8192.0, accuracy: 1e-4)
        XCTAssertEqual(def.yccToRgbMatrix[5], Float(1091) / 8192.0, accuracy: 1e-4)
        XCTAssertEqual(def.yccToRgbMatrix[7], Float(267) / 8192.0, accuracy: 1e-4)
        XCTAssertEqual(def.yccToRgbMatrix[8], Float(-5545) / 8192.0, accuracy: 1e-4)

        // Every row of lmsToBt2020Matrix MUST sum to 1.0 so neutral gray/white stays completely untinted
        for row in 0..<3 {
            let sum = def.lmsToBt2020Matrix[row * 3]
                + def.lmsToBt2020Matrix[row * 3 + 1]
                + def.lmsToBt2020Matrix[row * 3 + 2]
            XCTAssertEqual(sum, 1.0, accuracy: 1e-4, "lmsToBt2020Matrix row \(row) must have unit sum")
        }

        // Identity rgbToLms yields exact libplacebo dovi_lms2rgb matrix (colorspace.c:552-558)
        let identity: [Float] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        let fromIdentity = DolbyVisionColorMatrices.computeLmsToBt2020Matrix(rgbToLms: identity)
        for i in 0..<9 {
            XCTAssertEqual(
                fromIdentity[i],
                DolbyVisionColorMatrices.libplaceboDoviLms2Rgb[i],
                accuracy: 1e-4
            )
        }
    }

    func testParseMp4DvcCAndDvvCRecordsForProfile5Profile7AndProfile8() {
        let ftyp = wrapMp4Box(fourCC: "ftyp", payload: Array("isom\0\0\0\0isom".utf8))

        // Profile 5 dvcC
        let p5Bytes = ftyp + wrapMp4Box(
            fourCC: "moov",
            payload: wrapMp4Box(fourCC: "dvcC", payload: makeDvcC24Bytes(profile: 5, blCompatId: 0))
        )
        let p5 = DolbyVisionStreamProbe.probeData(Data(p5Bytes))
        XCTAssertTrue(p5.isDolbyVision)
        XCTAssertTrue(p5.isProfile5)
        XCTAssertEqual(p5.profile, 5)
        XCTAssertEqual(p5.blSignalCompatibilityId, 0)
        XCTAssertEqual(p5.source, .mp4DvcC)

        // Profile 8.1 dvvC (HDR10 backward compatible -> NOT Profile 5)
        let p8Bytes = ftyp + wrapMp4Box(
            fourCC: "moov",
            payload: wrapMp4Box(fourCC: "dvvC", payload: makeDvcC24Bytes(profile: 8, blCompatId: 1))
        )
        let p8 = DolbyVisionStreamProbe.probeData(Data(p8Bytes))
        XCTAssertTrue(p8.isDolbyVision)
        XCTAssertFalse(p8.isProfile5)
        XCTAssertEqual(p8.profile, 8)
        XCTAssertEqual(p8.blSignalCompatibilityId, 1)
        XCTAssertEqual(p8.source, .mp4DvcC)

        // Profile 7 dvcC (dual-layer FEL/MEL -> NOT Profile 5)
        let p7Bytes = ftyp + wrapMp4Box(
            fourCC: "moov",
            payload: wrapMp4Box(fourCC: "dvcC", payload: makeDvcC24Bytes(profile: 7, elPresent: true, blCompatId: 6))
        )
        let p7 = DolbyVisionStreamProbe.probeData(Data(p7Bytes))
        XCTAssertTrue(p7.isDolbyVision)
        XCTAssertFalse(p7.isProfile5)
        XCTAssertEqual(p7.profile, 7)
    }

    func testParseMatroskaEbmlBlockAdditionMappingDvcC() {
        // EBML Magic 0x1A45DFA3 + TrackEntry BlockAdditionMapping (0x41E4) -> BlockAddIDExtraData (0x41ED) containing 24B Profile 5 dvcC
        let dvcc = makeDvcC24Bytes(profile: 5, blCompatId: 0)
        var extraDataEl: [UInt8] = [0x41, 0xED, UInt8(0x80 | dvcc.count)]
        extraDataEl.append(contentsOf: dvcc)

        // Include BlockAddIDType (0x41E7) = 'dvcC' (0x64766343) inside BlockAdditionMapping (0x41E4)
        let blockAddTypeEl: [UInt8] = [0x41, 0xE7, 0x84, 0x64, 0x76, 0x63, 0x43]
        let mappingPayload = blockAddTypeEl + extraDataEl
        var mappingEl: [UInt8] = [0x41, 0xE4, UInt8(0x80 | mappingPayload.count)]
        mappingEl.append(contentsOf: mappingPayload)

        let ebmlHeader: [UInt8] = [0x1A, 0x45, 0xDF, 0xA3, 0x84, 0x42, 0x86, 0x81, 0x01]
        let mkvPrefix = Data(ebmlHeader + mappingEl)

        let result = DolbyVisionStreamProbe.probeData(mkvPrefix)
        XCTAssertTrue(result.isDolbyVision)
        XCTAssertTrue(result.isProfile5)
        XCTAssertEqual(result.profile, 5)
        XCTAssertEqual(result.source, .mkvBlockAddition)
    }

    func testParseHevcNalUnspec62RpuWithEpbRemovalAndUncompressedDmDataAndFallback() {
        // 1. Uncompressed VdrDmData with embedded 00 00 03 EPB bytes (triggered by 0x0000 in offsets & params)
        let rpuUncompressed = buildSyntheticHevcProfile5RpuAnnexB(includeUncompressedDmData: true)
        let hasEpbTriplet = rpuUncompressed.count >= 3 && (0...(rpuUncompressed.count - 3)).contains { idx in
            rpuUncompressed[idx] == 0x00 && rpuUncompressed[idx + 1] == 0x00 && rpuUncompressed[idx + 2] == 0x03
        }
        XCTAssertTrue(
            hasEpbTriplet,
            "Synthetic RPU must exercise 00 00 03 emulation prevention byte removal"
        )
        let mkvWithRpu = Data([0x1A, 0x45, 0xDF, 0xA3, 0x81, 0x00] + rpuUncompressed)
        let parsed = DolbyVisionStreamProbe.probeData(mkvWithRpu)
        XCTAssertTrue(parsed.isDolbyVision)
        XCTAssertTrue(parsed.isProfile5)
        XCTAssertTrue(parsed.rpuDetected)
        XCTAssertTrue(parsed.rpuDmDataExtracted)
        XCTAssertTrue(parsed.matrices.isFromRpu)
        XCTAssertEqual(parsed.matrices.yccToRgbMatrix[2], Float(706) / 8192.0, accuracy: 1e-4)
        XCTAssertEqual(parsed.matrices.yccToRgbOffset[1], 0.5, accuracy: 1e-4)
        for i in 0..<9 {
            XCTAssertEqual(
                parsed.matrices.lmsToBt2020Matrix[i],
                DolbyVisionColorMatrices.libplaceboDoviLms2Rgb[i],
                accuracy: 1e-4
            )
        }

        // 2. RPU without uncompressed DM data falls back cleanly to dovi_tool Profile5::dm_data()
        let rpuNoDm = buildSyntheticHevcProfile5RpuAnnexB(includeUncompressedDmData: false)
        let parsedFallback = DolbyVisionStreamProbe.probeData(Data(rpuNoDm))
        XCTAssertTrue(parsedFallback.isDolbyVision)
        XCTAssertTrue(parsedFallback.isProfile5)
        XCTAssertTrue(parsedFallback.rpuDetected)
        XCTAssertFalse(parsedFallback.rpuDmDataExtracted)
        XCTAssertEqual(parsedFallback.matrices, DolbyVisionColorMatrices.profile5Default)
    }

    func testHeuristicProfile5PreActivationRejectsHdr10CompatAndNon10Bit() {
        // Explicit DV tag + 10-bit HEVC + VUI unspecified (bt.709) -> pre-activate DV5
        XCTAssertTrue(
            DolbyVisionStreamProbe.shouldPreActivateHeuristicProfile5(
                videoCodec: "hevc",
                videoFormat: "yuv420p10",
                colormatrix: "bt.709",
                gamma: "bt.1886",
                primaries: "bt.709",
                title: "沙丘2.2160p.DV.MKV",
                originalUrl: "https://cdn.marco.test/dune2.2160p.DoVi.mkv",
                remarks: "杜比视界"
            )
        )

        // HDR10 compatibility layer release (Profile 8.1) -> MUST NOT force Profile 5 IPT-PQ-C2
        XCTAssertFalse(
            DolbyVisionStreamProbe.shouldPreActivateHeuristicProfile5(
                videoCodec: "hevc",
                videoFormat: "yuv420p10",
                colormatrix: "bt.709",
                gamma: "bt.1886",
                primaries: "bt.709",
                title: "Movie.2025.2160p.DV.HDR10.MKV",
                originalUrl: "https://cdn.marco.test/movie.dv.hdr10.mkv",
                remarks: "杜比视界/HDR10"
            )
        )

        // Explicit BT.2020 PQ VUI -> already HDR10/P8, not VUI-unspecified DV5
        XCTAssertFalse(
            DolbyVisionStreamProbe.shouldPreActivateHeuristicProfile5(
                videoCodec: "hevc",
                videoFormat: "yuv420p10",
                colormatrix: "bt.2020-ncl",
                gamma: "pq",
                primaries: "bt.2020",
                title: "Movie.2025.DV.MKV",
                originalUrl: "https://cdn.marco.test/movie.dv.mkv",
                remarks: "杜比视界"
            )
        )

        // 8-bit SDR H.264 -> never DV5
        XCTAssertFalse(
            DolbyVisionStreamProbe.shouldPreActivateHeuristicProfile5(
                videoCodec: "h264",
                videoFormat: "yuv420p",
                colormatrix: "bt.709",
                gamma: "bt.1886",
                primaries: "bt.709",
                title: "Movie.DV.MP4",
                originalUrl: "https://cdn.marco.test/movie.dv.mp4",
                remarks: "杜比视界"
            )
        )
    }

    func testAsyncLocalFileAndHttpRangeProbeUsesRange384KBAndNormalizedUrlCache() async throws {
        // 1. Local file probe
        let dvcc = makeDvcC24Bytes(profile: 5, blCompatId: 0)
        var extraDataEl: [UInt8] = [0x41, 0xED, UInt8(0x80 | dvcc.count)]
        extraDataEl.append(contentsOf: dvcc)
        var mappingEl: [UInt8] = [0x41, 0xE4, UInt8(0x80 | extraDataEl.count)]
        mappingEl.append(contentsOf: extraDataEl)
        let localPayload = Data([0x1A, 0x45, 0xDF, 0xA3, 0x81, 0x00] + mappingEl)

        let tmpUrl = FileManager.default.temporaryDirectory
            .appendingPathComponent("marco_v19_dv5_probe_\(UUID().uuidString).mkv")
        try localPayload.write(to: tmpUrl)
        defer { try? FileManager.default.removeItem(at: tmpUrl) }

        let probe = DolbyVisionStreamProbe()
        let localResult = await probe.probe(url: tmpUrl)
        XCTAssertTrue(localResult.isProfile5)
        XCTAssertEqual(localResult.source, .mkvBlockAddition)

        // 2. Remote HTTP Range probe + normalized URL caching (query token changes hit same cache entry)
        let ftyp = wrapMp4Box(fourCC: "ftyp", payload: Array("isom\0\0\0\0isom".utf8))
        let mp4Payload = Data(
            ftyp + wrapMp4Box(
                fourCC: "moov",
                payload: wrapMp4Box(fourCC: "dvcC", payload: makeDvcC24Bytes(profile: 5, blCompatId: 0))
            )
        )
        let requestCount = V19LockedBox(0)
        let capturedRangeHeader = V19LockedBox<String?>(nil)
        V19MockURLProtocol.setHandler { req in
            requestCount.withLock { $0 += 1 }
            capturedRangeHeader.value = req.value(forHTTPHeaderField: "Range")
            return .binary(mp4Payload, statusCode: 206)
        }

        let session = makeMockSession()
        let url1 = URL(string: "https://dv-probe.marco.test/films/dune2.mp4?token=first_sig")!
        let url2 = URL(string: "https://dv-probe.marco.test/films/dune2.mp4?token=second_sig")!

        let first = await probe.probe(url: url1, session: session)
        XCTAssertTrue(first.isProfile5)
        XCTAssertEqual(capturedRangeHeader.value, "bytes=0-393215")
        XCTAssertEqual(requestCount.value, 1)

        // Second request with different query token hits normalized cache without network call
        let second = await probe.probe(url: url2, session: session)
        XCTAssertEqual(second, first)
        XCTAssertEqual(requestCount.value, 1)
    }

    // MARK: - 2. Subtitle Markup Stripping & AI Sliding-Window Prioritized Batch Refinement Tests

    func testSubtitleDocumentCodecStripMarkupHandlesAssOverrideTagsNewlinesAndHtml() {
        let assLine = #"{\an8}{\pos(640,90)\fad(150,150)}你好\N<i>世界</i>"#
        XCTAssertEqual(SubtitleDocumentCodec.stripMarkup(assLine), "你好\n世界")

        let hardSpaceLine = #"{\b1}Hello\hWorld\n{\r}Line 2"#
        XCTAssertEqual(SubtitleDocumentCodec.stripMarkup(hardSpaceLine), "Hello World\nLine 2")
    }

    func testAiSubtitleRefinementPrioritizedBatchSlicesStartsAtCurrentPlaybackPosition() {
        let cues: [SubtitleCueItem] = (0..<60).map { idx in
            let start = Int64(idx * 3_000)
            return SubtitleCueItem(
                index: idx + 1,
                startMs: start,
                endMs: start + 2_500,
                text: "English subtitle line \(idx + 1)"
            )
        }
        let targetIndices = Array(0..<60)
        // Playback position is 75,000ms -> cue index 25 (which sits in batch 24..<36)
        let slices = AiSubtitleRefinementService.prioritizedBatchSlices(
            targetIndices: targetIndices,
            cues: cues,
            batchSize: 12,
            priorityPositionMs: 75_000
        )

        XCTAssertEqual(slices.count, 5)
        XCTAssertEqual(slices[0], Array(24..<36), "Current playback batch must refine first")
        XCTAssertEqual(slices[1], Array(36..<48), "Forward playback window must refine next")
        XCTAssertEqual(slices[2], Array(48..<60), "Remaining forward batches follow")
        XCTAssertEqual(slices[3], Array(12..<24), "Earlier batches backfill backward after forward pass")
        XCTAssertEqual(slices[4], Array(0..<12), "Earliest batch completes last")
    }

    func testAiSubtitleRefinementDocumentPrioritizesCurrentPositionBatchAndStreamsProgress() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("marco_v19_ai_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = IOSStorageManager(
            storageDirectory: tempDir,
            keychain: InMemoryKeychainStore()
        )
        storage.saveAiConfig(
            AiConfig(
                enabled: true,
                authMode: .apiKey,
                protocolType: .openaiCompatible,
                baseUrl: "https://ai-sub.marco.test/v1",
                model: "marco-test-model",
                fastModel: "marco-test-model",
                subtitleTranslateEnabled: true,
                subtitleRefinementMode: .alwaysRefine,
                subtitleDisplayStyle: .bilingualZhTop,
                autoOverwriteIncompleteSubtitles: true
            )
        )
        try storage.setAiSecret("sk-v19-test-key")

        // Build 16 English SRT cues (batchSize 8 -> 2 batches: indices 0..7 [0..24s] and 8..15 [24..48s])
        var srtLines: [String] = []
        for i in 0..<16 {
            let s = i * 3
            let e = s + 2
            srtLines.append("\(i + 1)")
            srtLines.append(String(format: "00:00:%02d,000 --> 00:00:%02d,000", s, e))
            srtLines.append("Hello from cue \(i + 1)")
            srtLines.append("")
        }
        let rawSrt = srtLines.joined(separator: "\n")

        let firstBatchUserPrompt = V19LockedBox<String>("")
        let requestOrder = V19LockedBox<[String]>([])
        V19MockURLProtocol.setHandler { req in
            let bodyData = req.httpBody ?? {
                guard let stream = req.httpBodyStream else { return Data() }
                stream.open()
                defer { stream.close() }
                var data = Data()
                var buf = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let n = stream.read(&buf, maxLength: buf.count)
                    if n <= 0 { break }
                    data.append(buf, count: n)
                }
                return data
            }()
            var userContent = String(decoding: bodyData, as: UTF8.self)
            if let reqObj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any],
               let messages = reqObj["messages"] as? [[String: Any]],
               let lastMsg = messages.last?["content"] as? String
            {
                userContent = lastMsg
            }
            requestOrder.withLock { list in
                if list.isEmpty { firstBatchUserPrompt.value = userContent }
                list.append(userContent)
            }

            // Parse the JSON array embedded after the batch header in userPrompt (`[{"i":8,"t":"..."}, ...]`)
            var items: [[String: Any]] = []
            if let startBracket = userContent.firstIndex(of: "["),
               let endBracket = userContent.lastIndex(of: "]"),
               startBracket <= endBracket
            {
                let jsonSlice = String(userContent[startBracket...endBracket])
                if let parsed = (try? JSONSerialization.jsonObject(with: Data(jsonSlice.utf8))) as? [[String: Any]] {
                    for entry in parsed {
                        if let idxVal = (entry["i"] as? NSNumber)?.intValue {
                            items.append(["i": idxVal, "t": "中文字幕第\(idxVal + 1)句"])
                        }
                    }
                }
            }
            let contentJson = (try? JSONSerialization.data(withJSONObject: ["items": items])) ?? Data("{\"items\":[]}".utf8)
            let contentStr = String(decoding: contentJson, as: UTF8.self)
            return .json([
                "choices": [
                    ["message": ["content": contentStr]]
                ],
                "usage": ["prompt_tokens": 40, "completion_tokens": 30],
            ])
        }

        let aiService = AiService(storage: storage, session: makeMockSession())
        let privKey = Curve25519.Signing.PrivateKey()
        let pubHex = privKey.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined()
        aiService.labPasscodePublicKeyHex = pubHex
        let labToken = try AiLabPasscodeVerifier.signForTesting(
            payload: ["v": 1, "tag": "v19-unit", "plat": "ios"],
            privateKey: privKey
        )
        _ = try aiService.saveLabPasscode(labToken, publicKeyHex: pubHex)
        let refinement = AiSubtitleRefinementService(aiService: aiService)
        let progressSnapshots = V19LockedBox<[(done: Int, total: Int, cue9Translated: Bool)]>([])

        let result = try await refinement.refineSubtitleDocument(
            rawSubtitle: rawSrt,
            workTitle: "测试电影",
            mode: .alwaysRefine,
            style: .bilingualZhTop,
            batchSize: 8,
            priorityPositionMs: 28_000, // Cue index 9 (27s..29s) sits in second batch (indices 8..15)
            onBatchProgress: { done, total, updatedCues in
                let cue9HasZh = updatedCues.count > 9 && (updatedCues[9].translatedText?.contains("中文") == true)
                progressSnapshots.withLock { $0.append((done, total, cue9HasZh)) }
            }
        )

        XCTAssertEqual(result.cues.count, 16)
        XCTAssertEqual(result.refinedCount, 16)
        XCTAssertTrue(
            firstBatchUserPrompt.value.contains("Hello from cue 10"),
            "Priority batch around 28,000ms (cue index 9 / cue 10) must be sent in the VERY FIRST API batch"
        )
        let snapshots = progressSnapshots.value
        XCTAssertEqual(snapshots.count, 2)
        XCTAssertTrue(
            snapshots.first?.cue9Translated == true,
            "First onBatchProgress callback must immediately contain translated cues around current playback position"
        )
    }

    // MARK: - 3. ClearLogo 4-Char 之/的 Equivalence, Douban Fast Bridge & Dual-Channel Vision Scheduler Tests

    func testFourCharZhiDeEquivalenceInTitleMatchScoreAndLogoVerifier() {
        let score = CuratedDiscoveryService.titleMatchScore(
            targetTitle: "神之乐团",
            candidateTitle: "神的乐团"
        )
        XCTAssertGreaterThanOrEqual(score, 90, "4-char 之/的 variants must match at high confidence")

        let verifyOk = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "神的乐团",
            targetTitle: "神之乐团"
        )
        XCTAssertTrue(verifyOk.accepted, "LogoTitleContentVerifier must accept 4-char 之/的 equivalent titles")

        let verifyMismatch = LogoTitleContentVerifier.evaluateTitleMatch(
            recognizedText: "神之武器",
            targetTitle: "神之乐团"
        )
        XCTAssertFalse(verifyMismatch.accepted, "Distinct 4-char titles must still be rejected")
    }

    func testDoubanFastMetadataBridgeRescuesAkaAliasesAndOriginalTitleAndCaches() async {
        let session = makeMockSession()
        let requestCount = V19LockedBox(0)

        V19MockURLProtocol.setHandler { req in
            requestCount.withLock { $0 += 1 }
            let urlStr = req.url?.absoluteString ?? ""
            let decodedQuery = req.url?.query?.removingPercentEncoding ?? ""
            if urlStr.contains("subject_suggest") {
                if decodedQuery.contains("被杀的那天") {
                    return .json([
                        [
                            "id": "35920144",
                            "title": "诱拐之日",
                            "sub_title": "유괴의 날",
                            "year": "2023",
                            "img": "https://img.marco.test/kidnapping_day.jpg",
                        ]
                    ])
                }
                if decodedQuery.contains("后室") {
                    return .json([
                        [
                            "id": "36298765",
                            "title": "后室",
                            "sub_title": "Backrooms",
                            "year": "2026",
                            "img": "https://img.marco.test/backrooms.jpg",
                        ]
                    ])
                }
            }
            if urlStr.contains("/rexxar/api/v2/tv/35920144") || urlStr.contains("/rexxar/api/v2/movie/35920144") {
                return .json([
                    "id": "35920144",
                    "title": "诱拐之日",
                    "original_title": "유괴의 날",
                    "aka": ["被杀的那天", "绑架之日", "The Kidnapping Day"],
                    "year": "2023",
                    "countries": ["韩国"],
                    "genres": ["悬疑", "犯罪"],
                    "pic": ["large": "https://img.marco.test/kidnapping_day_hd.jpg"],
                    "rating": ["value": 8.4],
                ])
            }
            if urlStr.contains("/rexxar/api/v2/movie/36298765") {
                return .json([
                    "id": "36298765",
                    "title": "后室",
                    "original_title": "Backrooms",
                    "aka": ["The Backrooms"],
                    "year": "2026",
                    "countries": ["美国"],
                    "genres": ["科幻", "惊悚"],
                    "pic": ["large": "https://img.marco.test/backrooms_hd.jpg"],
                    "rating": ["value": 7.9],
                ])
            }
            return .json([:], statusCode: 404)
        }

        // 1. Alias rescue: 被杀的那天 -> 诱拐之日 (via aka)
        let aliasMeta = await StylizedTitleLogoService.resolveDoubanFastMetadata(
            title: "被杀的那天",
            year: nil,
            session: session
        )
        XCTAssertNotNil(aliasMeta)
        XCTAssertEqual(aliasMeta?.canonicalTitle, "诱拐之日")
        XCTAssertEqual(aliasMeta?.year, "2023")
        XCTAssertEqual(aliasMeta?.area, "韩国")
        XCTAssertTrue(aliasMeta?.akaTitles.contains("被杀的那天") == true)
        XCTAssertEqual(aliasMeta?.hdPosterUrl, "https://img.marco.test/kidnapping_day_hd.jpg")

        // Verify 0ms memory cache lookup works for BOTH raw alias and canonical title
        let cachedByAlias = StylizedTitleLogoService.cachedDoubanFastMetadata(title: "被杀的那天")
        let cachedByCanonical = StylizedTitleLogoService.cachedDoubanFastMetadata(title: "诱拐之日", year: "2023")
        XCTAssertEqual(cachedByAlias?.canonicalTitle, "诱拐之日")
        XCTAssertEqual(cachedByCanonical?.canonicalTitle, "诱拐之日")

        // 2. Original foreign title bridge: 后室 -> Backrooms
        let foreignMeta = await StylizedTitleLogoService.resolveDoubanFastMetadata(
            title: "后室",
            year: "2026",
            session: session
        )
        XCTAssertNotNil(foreignMeta)
        XCTAssertEqual(foreignMeta?.canonicalTitle, "后室")
        XCTAssertEqual(foreignMeta?.originalTitle, "Backrooms")
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    private func makeTransparentPng(
        width: Int,
        height: Int,
        draw: (CGContext) -> Void
    ) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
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
        draw(ctx)
        let cgImage = try XCTUnwrap(ctx.makeImage())
        let mutable = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(mutable as CFMutableData, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return mutable as Data
    }

    func testStrictWideWordmarkConnectedComponentCheckAndDomesticCalligraphyBypass() throws {
        // 1. Multi-stroke wide calligraphy wordmark (4 separated stylized glyph clusters across 420x110 canvas)
        let calligraphyPng = try makeTransparentPng(width: 420, height: 110) { ctx in
            ctx.setFillColor(red: 0.98, green: 0.96, blue: 0.90, alpha: 1.0)
            let xPositions: [CGFloat] = [28, 122, 218, 314]
            for x in xPositions {
                ctx.fill(CGRect(x: x, y: 18, width: 16, height: 74))
                ctx.fill(CGRect(x: x + 22, y: 26, width: 42, height: 14))
                ctx.fill(CGRect(x: x + 36, y: 46, width: 16, height: 42))
            }
        }
        XCTAssertTrue(
            TransparentLogoValidator.passesStrictWideWordmarkConnectedComponentCheck(imageData: calligraphyPng),
            "Multi-stroke transparent wide wordmark must pass strict connected-component check"
        )

        // 2. Single solid opaque banner box (must be rejected even with transparent border)
        let solidBoxPng = try makeTransparentPng(width: 420, height: 110) { ctx in
            ctx.setFillColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1.0)
            ctx.fill(CGRect(x: 30, y: 20, width: 360, height: 70))
        }
        XCTAssertFalse(
            TransparentLogoValidator.passesStrictWideWordmarkConnectedComponentCheck(imageData: solidBoxPng),
            "Single solid banner box must fail strict connected-component wordmark check"
        )

        // 3. Conflicting OCR text (e.g. film festival banner) is ALWAYS 100% rejected even when bypass enabled
        let festivalConflict = LogoTitleVerificationResult(
            accepted: false,
            recognizedText: "北京国际电影节",
            matchedRatio: 0.0,
            reason: "watermark_or_spam_rejected:电影节"
        )
        XCTAssertFalse(
            StylizedTitleLogoService.shouldAcceptTitleVerificationOutcome(
                festivalConflict,
                imageData: calligraphyPng,
                allowCalligraphyEmptyOcrBypass: true
            )
        )

        // 4. Non-empty wrong-title OCR is ALWAYS 100% rejected even when bypass enabled
        let wrongTitleConflict = LogoTitleVerificationResult(
            accepted: false,
            recognizedText: "完全无关片名",
            matchedRatio: 0.0,
            reason: "title_mismatch"
        )
        XCTAssertFalse(
            StylizedTitleLogoService.shouldAcceptTitleVerificationOutcome(
                wrongTitleConflict,
                imageData: calligraphyPng,
                allowCalligraphyEmptyOcrBypass: true
            )
        )

        // 5. Empty OCR on TMDB / Bing (bypass == false) remains 100% strictly rejected
        let emptyOcr = LogoTitleVerificationResult(
            accepted: false,
            recognizedText: "",
            matchedRatio: 0.0,
            reason: "empty_ocr_no_text"
        )
        XCTAssertFalse(
            StylizedTitleLogoService.shouldAcceptTitleVerificationOutcome(
                emptyOcr,
                imageData: calligraphyPng,
                allowCalligraphyEmptyOcrBypass: false
            )
        )

        // 6. Empty OCR on high-score domestic explicit logo (bypass == true):
        //    accepts multi-stroke transparent wide wordmark, rejects solid banner box
        XCTAssertTrue(
            StylizedTitleLogoService.shouldAcceptTitleVerificationOutcome(
                emptyOcr,
                imageData: calligraphyPng,
                allowCalligraphyEmptyOcrBypass: true
            )
        )
        XCTAssertFalse(
            StylizedTitleLogoService.shouldAcceptTitleVerificationOutcome(
                emptyOcr,
                imageData: solidBoxPng,
                allowCalligraphyEmptyOcrBypass: true
            )
        )
    }
    #endif

    func testDualChannelVisionSchedulerConcurrencyCapsLifoAndResetCancellation() async {
        XCTAssertEqual(StylizedTitleLogoService.authoritativeVisionMaxConcurrency, 3)
        XCTAssertEqual(StylizedTitleLogoService.fallbackVisionMaxConcurrency, 2)
        XCTAssertEqual(StylizedTitleLogoService.totalVisionMaxConcurrency, 4)

        let service = StylizedTitleLogoService()
        let activeAuth = V19LockedBox(0)
        let peakAuth = V19LockedBox(0)
        let activeFallback = V19LockedBox(0)
        let peakFallback = V19LockedBox(0)
        let peakTotal = V19LockedBox(0)

        await withTaskGroup(of: Int?.self) { group in
            for idx in 0..<6 {
                group.addTask {
                    await service.runVisionScheduledForTesting(isAuthoritative: true) {
                        let curA = activeAuth.withLock { v -> Int in
                            v += 1
                            return v
                        }
                        peakAuth.withLock { if curA > $0 { $0 = curA } }
                        let curT = curA + activeFallback.value
                        peakTotal.withLock { if curT > $0 { $0 = curT } }
                        Thread.sleep(forTimeInterval: 0.05)
                        activeAuth.withLock { $0 -= 1 }
                        return idx
                    }
                }
            }
            for idx in 0..<4 {
                group.addTask {
                    await service.runVisionScheduledForTesting(isAuthoritative: false) {
                        let curF = activeFallback.withLock { v -> Int in
                            v += 1
                            return v
                        }
                        peakFallback.withLock { if curF > $0 { $0 = curF } }
                        let curT = curF + activeAuth.value
                        peakTotal.withLock { if curT > $0 { $0 = curT } }
                        Thread.sleep(forTimeInterval: 0.05)
                        activeFallback.withLock { $0 -= 1 }
                        return 100 + idx
                    }
                }
            }
            var completed = 0
            while await group.next() != nil {
                completed += 1
            }
            XCTAssertEqual(completed, 10)
        }

        XCTAssertGreaterThanOrEqual(peakAuth.value, 2, "Authoritative Vision channel must run concurrently (no serial lock)")
        XCTAssertLessThanOrEqual(peakAuth.value, 3, "Authoritative Vision channel cap is 3")
        XCTAssertLessThanOrEqual(peakFallback.value, 2, "Fallback Vision channel cap is 2")
        XCTAssertLessThanOrEqual(peakTotal.value, 4, "Total Vision concurrency cap is 4")

        // Verify resetTransientStateForSiteChangeOrRefresh() eagerly drains queued jobs with nil without deadlocking
        let gate = DispatchSemaphore(value: 0)
        let startedCount = V19LockedBox(0)
        let blockerTasks = (0..<3).map { _ in
            Task {
                await service.runVisionScheduledForTesting(isAuthoritative: true) { () -> Int? in
                    startedCount.withLock { $0 += 1 }
                    _ = gate.wait(timeout: .now() + 2.0)
                    return 1
                }
            }
        }
        // Wait briefly for the 3 active slots to fill
        let deadline = Date().addingTimeInterval(1.0)
        while startedCount.value < 3 && Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        let queuedTask = Task {
            await service.runVisionScheduledForTesting(isAuthoritative: true) { () -> Int? in
                return 999
            }
        }
        try? await Task.sleep(nanoseconds: 30_000_000)
        service.resetTransientStateForSiteChangeOrRefresh()

        let queuedOutcome = await queuedTask.value
        XCTAssertNil(queuedOutcome, "Queued Vision job from previous source must cancel immediately with nil on site switch/refresh")

        for _ in 0..<3 { gate.signal() }
        for t in blockerTasks { _ = await t.value }
    }
}
