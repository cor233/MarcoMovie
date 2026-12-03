// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

/// Static configuration extracted from reviewed WoGG JAR/DEX archives without
/// ever loading or executing imported Android bytecode.
public struct WoggPluginConfiguration: Equatable, Sendable {
    public let origins: [String]
    public let userAgent: String

    public init(origins: [String], userAgent: String) {
        self.origins = origins
        self.userAgent = userAgent
    }

    private static let maxArchiveBytes = 48 * 1024 * 1024
    private static let maxDexBytes = 24 * 1024 * 1024

    private struct PinnedProfile {
        let dexSha256: String
        let offset: Int
        let uaMask: UInt16
        let originMasks: [UInt16]
    }

    private static let pinnedProfiles: [String: PinnedProfile] = [
        "da3f3a7afcfcded4d58d9c3a574dfb5cb2ddcc3db4290b7d8b3a7346f9ee8096": PinnedProfile(
            dexSha256: "3d92d4cd3d3c11896d4a2a576e06fd68748b4944c6bc2330357c4c2085ffa47d",
            offset: 1_620_732,
            uaMask: 974,
            originMasks: [1112, 1852, 1824, 1782, 1412]
        ),
        "88e67402129e7db92669fb351397ecd4d09709e6c70b577f22a19cfb0ad5f204": PinnedProfile(
            dexSha256: "ca0f07bd6f82fa9508e7dbe72157e15e478dbf2a2d60d255a4aea4c6d1cb35f1",
            offset: 1_724_260,
            uaMask: 1947,
            originMasks: [2183, 731, 581, 1275, 1715]
        ),
        "6f88b2001d45018aad4e7293566ef739be92dee85c123db4cc062539973fe799": PinnedProfile(
            dexSha256: "b28e57ec8b7e965572a374284c836650b1af753d52ef1d68c6e8f0a7af2ee0f9",
            offset: 1_585_832,
            uaMask: 3081,
            originMasks: [1908, 388, 2452, 1453, 2595]
        ),
        "805128011cf4e3b63fdbc998840c7b51ba1c07d8f53754d55541818aaada5781": PinnedProfile(
            dexSha256: "2cbefde6313a5a65ad80dd8aeedb42339653de8810680e5ee2b2a0249598d6c9",
            offset: 1_596_392,
            uaMask: 680,
            originMasks: [1323, 432, 1310, 2725, 1625]
        ),
    ]

    public static func extract(from archiveData: Data) throws -> WoggPluginConfiguration {
        guard !archiveData.isEmpty, archiveData.count <= maxArchiveBytes else {
            throw MarcoError.invalidFormat("玩偶插件包为空或超过大小限制")
        }
        guard archiveData.count >= 22, archiveData[archiveData.startIndex] == 0x50, archiveData[archiveData.startIndex + 1] == 0x4B else {
            throw MarcoError.invalidFormat("此版本玩偶插件尚未完成适配，请保留原订阅并更新应用")
        }

        let outerSha = sha256Hex(archiveData)
        if let profile = pinnedProfiles[outerSha],
           let outerEntries = try? extractZipEntries(from: archiveData, wantedNames: ["assets/ftyshinidie.guard"]),
           let guardRaw = outerEntries["assets/ftyshinidie.guard"]
        {
            var payload = [UInt8](guardRaw)
            for i in 0..<payload.count {
                let b = payload[i]
                if b == 1 || b == 2 || b == 5 || b == 6 {
                    payload[i] = b ^ 7
                }
            }
            if let innerEntries = try? extractZipEntries(from: Data(payload), wantedNames: ["classes.dex"]),
               let dex = innerEntries["classes.dex"],
               dex.count <= maxDexBytes,
               sha256Hex(dex) == profile.dexSha256,
               profile.offset >= 0,
               profile.offset + 1548 * 2 <= dex.count
            {
                let bytes = [UInt8](dex)
                func decodeSlice(_ start: Int, _ length: Int, _ mask: UInt16) -> String {
                    var units: [UInt16] = []
                    units.reserveCapacity(length)
                    for i in start..<(start + length) {
                        let off = profile.offset + i * 2
                        let val = UInt16(bytes[off]) | (UInt16(bytes[off + 1]) << 8)
                        units.append(val ^ mask)
                    }
                    return String(utf16CodeUnits: units, count: units.count)
                }
                return try validatedConfiguration(
                    origins: [
                        decodeSlice(796, 26, profile.originMasks[0]),
                        decodeSlice(822, 31, profile.originMasks[1]),
                        decodeSlice(853, 21, profile.originMasks[2]),
                        decodeSlice(874, 26, profile.originMasks[3]),
                        decodeSlice(900, 20, profile.originMasks[4]),
                    ],
                    userAgent: decodeSlice(43, 111, profile.uaMask)
                )
            }
        }

        // General multi-DEX + any `assets/*.guard` + top-level `classes*.dex` extraction
        // without locking to a single native `.so` SHA.
        let dexBuffers = JarDexAnalyzer.extractAllDexBuffers(from: archiveData)
        for dex in dexBuffers where dex.count <= maxDexBytes {
            if let parsed = try? extractFromDex(dex) {
                return parsed
            }
        }

        // Fallback to general static DEX analyzer for newer WoGG variants
        let analysis = JarDexAnalyzer.analyze(
            jarData: archiveData,
            api: "csp_WoGG",
            siteKey: "WoGG",
            siteName: "玩偶"
        )
        let candidateOrigins = analysis.candidateDomains
        if !candidateOrigins.isEmpty {
            let ua = analysis.userAgents.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return try validatedConfiguration(
                origins: candidateOrigins,
                userAgent: ua.isEmpty ? "Mozilla/5.0" : ua
            )
        }

        throw MarcoError.invalidFormat("未能从玩偶插件包中解析出有效站点地址")
    }

    /// Structurally extracts WoGG origins and User-Agent from an unexecuted DEX
    /// bytecode table and `<clinit>` XOR-masked short array.
    public static func extractFromDex(_ dexData: Data) throws -> WoggPluginConfiguration {
        let dex = [UInt8](dexData)
        func fail() throws -> Never {
            throw MarcoError.invalidFormat("玩偶插件数据校验失败")
        }
        guard dex.count >= 112, dex.count <= maxDexBytes else { try fail() }
        guard dex[0] == 0x64, dex[1] == 0x65, dex[2] == 0x78, dex[3] == 0x0A,
              dex[4] == 0x30, (dex[5] == 0x33 || dex[5] == 0x34), dex[7] == 0x00
        else { try fail() }

        func u16(_ off: Int) throws -> Int {
            guard off >= 0, off + 2 <= dex.count else { try fail() }
            return Int(dex[off]) | (Int(dex[off + 1]) << 8)
        }
        func u32(_ off: Int) throws -> Int {
            guard off >= 0, off + 4 <= dex.count else { try fail() }
            let v = UInt32(dex[off])
                | (UInt32(dex[off + 1]) << 8)
                | (UInt32(dex[off + 2]) << 16)
                | (UInt32(dex[off + 3]) << 24)
            return Int(v)
        }
        func s32(_ off: Int) throws -> Int {
            guard off >= 0, off + 4 <= dex.count else { try fail() }
            let v = UInt32(dex[off])
                | (UInt32(dex[off + 1]) << 8)
                | (UInt32(dex[off + 2]) << 16)
                | (UInt32(dex[off + 3]) << 24)
            return Int(Int32(bitPattern: v))
        }

        guard try u32(32) == dex.count, try u32(36) == 112, try u32(40) == 0x1234_5678 else {
            try fail()
        }

        func uleb(_ off: Int) throws -> (value: Int, next: Int) {
            var value = 0
            for i in 0..<5 {
                guard off + i < dex.count else { try fail() }
                let b = Int(dex[off + i])
                if i == 4 && b > 15 { try fail() }
                value += (b & 0x7F) << (i * 7)
                if (b & 0x80) == 0 {
                    return (value, off + i + 1)
                }
            }
            try fail()
        }

        func tableOffsets(_ headerOff: Int, stride: Int) throws -> [Int] {
            let count = try u32(headerOff)
            let offset = try u32(headerOff + 4)
            guard count >= 0, count <= 262_144, offset >= 0, offset + count * stride <= dex.count else {
                try fail()
            }
            return (0..<count).map { offset + $0 * stride }
        }

        let stringPtrs = try tableOffsets(56, stride: 4)
        let typePtrs = try tableOffsets(64, stride: 4)
        let protoPtrs = try tableOffsets(72, stride: 12)
        let fieldPtrs = try tableOffsets(80, stride: 8)
        let methodPtrs = try tableOffsets(88, stride: 8)
        let classPtrs = try tableOffsets(96, stride: 32)

        var stringCache = [String?](repeating: nil, count: stringPtrs.count)
        func readString(_ index: Int) throws -> String {
            guard index >= 0, index < stringPtrs.count else { try fail() }
            if let cached = stringCache[index] { return cached }
            let strOff = try u32(stringPtrs[index])
            let hdr = try uleb(strOff)
            let utf16Len = hdr.value
            guard utf16Len <= 1_048_576 else { try fail() }
            var p = hdr.next
            var units: [UInt16] = []
            units.reserveCapacity(utf16Len)
            while units.count < utf16Len {
                guard p < dex.count else { try fail() }
                let b0 = Int(dex[p]); p += 1
                if b0 > 0 && b0 < 0x80 {
                    units.append(UInt16(b0))
                } else if (b0 & 0xE0) == 0xC0 {
                    guard p < dex.count else { try fail() }
                    let b1 = Int(dex[p]); p += 1
                    guard (b1 & 0xC0) == 0x80 else { try fail() }
                    let v = ((b0 & 0x1F) << 6) | (b1 & 0x3F)
                    if v < 0x80 && v != 0 { try fail() }
                    units.append(UInt16(v))
                } else if (b0 & 0xF0) == 0xE0 {
                    guard p + 1 < dex.count else { try fail() }
                    let b1 = Int(dex[p]); p += 1
                    let b2 = Int(dex[p]); p += 1
                    guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80 else { try fail() }
                    let v = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F)
                    guard v >= 0x800 else { try fail() }
                    units.append(UInt16(v))
                } else {
                    try fail()
                }
            }
            guard p < dex.count, dex[p] == 0 else { try fail() }
            let decoded = String(utf16CodeUnits: units, count: units.count)
            stringCache[index] = decoded
            return decoded
        }

        func readType(_ index: Int) throws -> String {
            guard index >= 0, index < typePtrs.count else { try fail() }
            return try readString(try u32(typePtrs[index]))
        }

        func protoSig(_ protoIdx: Int) throws -> String {
            guard protoIdx >= 0, protoIdx < protoPtrs.count else { try fail() }
            let pOff = protoPtrs[protoIdx]
            let ret = try readType(try u32(pOff + 4))
            let paramsOff = try u32(pOff + 8)
            if paramsOff == 0 { return "\(ret)()" }
            let n = try u32(paramsOff)
            guard n >= 0, n <= 256, paramsOff + 4 + n * 2 <= dex.count else { try fail() }
            var params: [String] = []
            params.reserveCapacity(n)
            for i in 0..<n {
                params.append(try readType(try u16(paramsOff + 4 + i * 2)))
            }
            return "\(ret)(\(params.joined(separator: ",")))"
        }

        func insnWidth(_ codeOff: Int, _ unit: Int, _ size: Int) throws -> Int {
            guard unit >= 0, unit < size else { try fail() }
            let ins = codeOff + 16 + unit * 2
            let w0 = try u16(ins)
            let width: Int
            if w0 == 0x0100 {
                guard unit + 4 <= size else { try fail() }
                width = 4 + (try u16(ins + 2)) * 2
            } else if w0 == 0x0200 {
                guard unit + 2 <= size else { try fail() }
                width = 2 + (try u16(ins + 2)) * 4
            } else if w0 == 0x0300 {
                guard unit + 4 <= size else { try fail() }
                let elemWidth = try u16(ins + 2)
                let elemCount = try u32(ins + 4)
                guard elemWidth <= 16, elemCount <= 65_536 else { try fail() }
                width = 4 + ((elemWidth * elemCount + 1) / 2)
            } else {
                let op = w0 & 0xFF
                if op == 0x18 {
                    width = 5
                } else if op == 0x03 || op == 0x06 || op == 0x09 || op == 0x14 || op == 0x17 || op == 0x1B
                    || (op >= 0x24 && op <= 0x26)
                    || (op >= 0x2A && op <= 0x2C)
                    || (op >= 0x6E && op <= 0x72)
                    || (op >= 0x74 && op <= 0x78)
                {
                    width = 3
                } else if op == 0x02 || op == 0x05 || op == 0x08 || op == 0x13 || op == 0x15 || op == 0x16
                    || op == 0x19 || op == 0x1A || op == 0x1C || op == 0x1F || op == 0x20 || op == 0x22
                    || op == 0x23 || op == 0x29
                    || (op >= 0x2D && op <= 0x3D)
                    || (op >= 0x44 && op <= 0x6D)
                    || (op >= 0x90 && op <= 0xAF)
                    || (op >= 0xD0 && op <= 0xE2)
                {
                    width = 2
                } else {
                    width = 1
                }
            }
            guard width >= 1, unit + width <= size else { try fail() }
            return width
        }

        let woggCls = "Lcom/github/catvod/spider/WoGG;"
        var woggClassOff: Int?
        for cOff in classPtrs {
            if try readType(try u32(cOff)) == woggCls {
                if woggClassOff != nil { try fail() }
                woggClassOff = cOff
            }
        }
        guard let foundClassOff = woggClassOff else { try fail() }
        let classDataOff = try u32(foundClassOff + 24)
        guard classDataOff != 0 else { try fail() }

        var p = classDataOff
        var counts: [Int] = []
        for _ in 0..<4 {
            let r = try uleb(p)
            guard r.value <= 65_536 else { try fail() }
            counts.append(r.value)
            p = r.next
        }
        for _ in 0..<(counts[0] + counts[1]) {
            p = try uleb(p).next
            p = try uleb(p).next
        }

        var methods: [(name: String, sig: String, offset: Int, size: Int)] = []
        for count in [counts[2], counts[3]] {
            var idx = 0
            for _ in 0..<count {
                let d = try uleb(p)
                p = try uleb(d.next).next
                let c = try uleb(p)
                p = c.next
                idx += d.value
                guard idx >= 0, idx < methodPtrs.count else { try fail() }
                let mPtr = methodPtrs[idx]
                let owner = try readType(try u16(mPtr))
                let sig = try protoSig(try u16(mPtr + 2))
                let name = try readString(try u32(mPtr + 4))
                if owner == woggCls && c.value != 0 {
                    let size = try u32(c.value + 12)
                    guard size > 0, size <= 65_536, c.value + 16 + size * 2 <= dex.count else { try fail() }
                    methods.append((name, sig, c.value, size))
                }
            }
        }

        guard let clinit = methods.first(where: { $0.name == "<clinit>" && $0.sig == "V()" }) else {
            try fail()
        }
        guard clinit.size >= 14, try u16(clinit.offset + 2) == 0 else { try fail() }
        let start = clinit.offset + 16
        guard try u16(start) == 0x0013,
              try u16(start + 4) == 0x0023,
              try readType(try u16(start + 6)) == "[S",
              try u16(start + 8) == 0x0026,
              try u16(start + 14) == 0x0069
        else { try fail() }

        let count = try u16(start + 2)
        let payloadUnit = 4 + (try u32(start + 10))
        let fieldIdx = try u16(start + 16)
        guard fieldIdx >= 0, fieldIdx < fieldPtrs.count else { try fail() }
        let fPtr = fieldPtrs[fieldIdx]
        guard try readType(try u16(fPtr)) == woggCls, try readType(try u16(fPtr + 2)) == "[S" else { try fail() }
        guard count > 0, count <= 8192, payloadUnit >= 10, payloadUnit + 4 + count <= clinit.size else { try fail() }
        let payloadOff = start + payloadUnit * 2
        guard try u16(payloadOff) == 0x0300, try u16(payloadOff + 2) == 2, try u32(payloadOff + 4) == count else {
            try fail()
        }

        var values: [UInt16] = []
        values.reserveCapacity(count)
        for i in 0..<count {
            values.append(UInt16(try u16(payloadOff + 8 + i * 2)))
        }

        var maskBySlice: [String: UInt16] = [:]
        var byMethod: [String: [String]] = [:]

        for m in methods {
            var headerRegs: [Int: Int]?
            var regs: [Int: Int] = [:]
            var decodedList: [String] = []
            var u = 0
            while u < m.size {
                let width = try insnWidth(m.offset, u, m.size)
                let ins = m.offset + 16 + u * 2
                let w0 = try u16(ins)
                let op = w0 & 0xFF
                if w0 != 0x0100 && w0 != 0x0200 && w0 != 0x0300 {
                    if op == 0x12 {
                        var v = (w0 >> 12) & 0xF
                        if v >= 8 { v -= 16 }
                        regs[(w0 >> 8) & 0xF] = v
                    } else if op == 0x13 {
                        let raw = try u16(ins + 2)
                        regs[w0 >> 8] = raw >= 0x8000 ? raw - 0x10000 : raw
                    } else if op == 0x14 {
                        regs[w0 >> 8] = try s32(ins + 2)
                    } else if op == 0x15 {
                        let hi = UInt32(try u16(ins + 2)) << 16
                        regs[w0 >> 8] = Int(Int32(bitPattern: hi))
                    } else if op == 0x01 {
                        let dst = (w0 >> 8) & 0xF
                        let src = (w0 >> 12) & 0xF
                        if let v = regs[src] { regs[dst] = v } else { regs.removeValue(forKey: dst) }
                    } else if op == 0x02 {
                        let dst = w0 >> 8
                        let src = try u16(ins + 2)
                        if let v = regs[src] { regs[dst] = v } else { regs.removeValue(forKey: dst) }
                    } else if op == 0x03 {
                        let dst = try u16(ins + 2)
                        let src = try u16(ins + 4)
                        if let v = regs[src] { regs[dst] = v } else { regs.removeValue(forKey: dst) }
                    } else if op == 0x0A || op == 0x0C || op == 0x1A || op == 0x1B || op == 0x22 {
                        regs.removeValue(forKey: w0 >> 8)
                    } else if op == 0x2B || op == 0x2C {
                        if headerRegs == nil { headerRegs = regs }
                    } else if op == 0x28 || op == 0x29 || op == 0x2A || (op >= 0x0E && op <= 0x11) || op == 0x27 {
                        if let hr = headerRegs { regs = hr }
                    } else if (op == 0x71 || op == 0x77) && u + 2 < m.size {
                        let mIdx = try u16(ins + 2)
                        guard mIdx < methodPtrs.count else { try fail() }
                        let targetSig = try protoSig(try u16(methodPtrs[mIdx] + 2))
                        if targetSig == "Ljava/lang/String;([S,I,I,I)" {
                            var rS: Int?
                            var rL: Int?
                            var rM: Int?
                            if op == 0x71 && ((w0 >> 12) & 0xF) == 4 {
                                let w2 = try u16(ins + 4)
                                rS = (w2 >> 4) & 0xF
                                rL = (w2 >> 8) & 0xF
                                rM = (w2 >> 12) & 0xF
                            } else if op == 0x77 && (w0 >> 8) == 4 {
                                let baseReg = try u16(ins + 4)
                                rS = baseReg + 1
                                rL = baseReg + 2
                                rM = baseReg + 3
                            }
                            if let rS = rS, let rL = rL, let rM = rM,
                               let st = regs[rS], let ln = regs[rL], let rawMk = regs[rM],
                               st >= 0, ln >= 0, st + ln <= values.count
                            {
                                let mk = UInt16(rawMk & 0xFFFF)
                                maskBySlice["\(st):\(ln)"] = mk
                                let chars = (st..<(st + ln)).map { values[$0] ^ mk }
                                decodedList.append(String(utf16CodeUnits: chars, count: chars.count))
                            }
                        }
                    }
                }
                u += width
            }
            if !decodedList.isEmpty {
                byMethod[m.name, default: []].append(contentsOf: decodedList)
            }
        }

        func decodeSlice(_ st: Int, _ ln: Int) throws -> String {
            guard let mk = maskBySlice["\(st):\(ln)"], st + ln <= values.count else { try fail() }
            let chars = (st..<(st + ln)).map { values[$0] ^ mk }
            return String(utf16CodeUnits: chars, count: chars.count)
        }

        let originSlices = [(796, 26), (822, 31), (853, 21), (874, 26), (900, 20)]
        let origins: [String]
        if originSlices.allSatisfy({ maskBySlice["\($0.0):\($0.1)"] != nil }) {
            origins = try originSlices.map { try decodeSlice($0.0, $0.1) }
        } else {
            let keyStrings = byMethod["getKey"] ?? []
            origins = keyStrings.filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
        }

        let userAgent: String
        if maskBySlice["43:111"] != nil {
            userAgent = try decodeSlice(43, 111)
        } else {
            let initStrings = byMethod["<init>"] ?? []
            let uaCands = initStrings.filter { $0.hasPrefix("Mozilla/") }
            guard uaCands.count == 1, let only = uaCands.first else { try fail() }
            userAgent = only
        }

        return try validatedConfiguration(origins: origins, userAgent: userAgent)
    }

    private static func validatedConfiguration(
        origins: [String],
        userAgent: String
    ) throws -> WoggPluginConfiguration {
        guard !origins.isEmpty, origins.count <= 16 else {
            throw MarcoError.invalidFormat("玩偶插件数据校验失败")
        }
        var cleanOrigins: [String] = []
        for raw in origins {
            guard !raw.isEmpty, raw.count <= 2048,
                  !raw.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F || $0 == "\\" }),
                  let comps = URLComponents(string: raw),
                  let scheme = comps.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  let host = comps.host, !host.isEmpty,
                  (comps.user ?? "").isEmpty,
                  (comps.password ?? "").isEmpty,
                  comps.query == nil,
                  comps.fragment == nil,
                  (comps.path.isEmpty || comps.path == "/")
            else {
                throw MarcoError.invalidFormat("玩偶插件数据校验失败")
            }
            cleanOrigins.append(raw)
        }
        guard !userAgent.isEmpty, userAgent.count <= 512,
              !userAgent.unicodeScalars.contains(where: { $0.value == 0x0D || $0.value == 0x0A || $0.value == 0x00 })
        else {
            throw MarcoError.invalidFormat("玩偶插件数据校验失败")
        }
        return WoggPluginConfiguration(origins: cleanOrigins, userAgent: userAgent)
    }

    // MARK: - Bounded Pure-Swift ZIP Reader (Stored + Deflate + CRC32)

    private static func extractZipEntries(from data: Data, wantedNames: Set<String>) throws -> [String: Data] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw MarcoError.invalidFormat("ZIP 结构无效") }

        func readU16(_ off: Int) -> Int {
            Int(bytes[off]) | (Int(bytes[off + 1]) << 8)
        }
        func readU32(_ off: Int) -> UInt32 {
            UInt32(bytes[off])
                | (UInt32(bytes[off + 1]) << 8)
                | (UInt32(bytes[off + 2]) << 16)
                | (UInt32(bytes[off + 3]) << 24)
        }

        // Locate End of Central Directory (PK\x05\x06) scanning backwards up to 65557 bytes
        let minEocdPos = max(0, bytes.count - 65_557)
        var eocdOffset: Int?
        var pos = bytes.count - 22
        while pos >= minEocdPos {
            if bytes[pos] == 0x50 && bytes[pos + 1] == 0x4B && bytes[pos + 2] == 0x05 && bytes[pos + 3] == 0x06 {
                let commentLen = readU16(pos + 20)
                if pos + 22 + commentLen == bytes.count {
                    eocdOffset = pos
                    break
                }
            }
            pos -= 1
        }
        guard let eocd = eocdOffset else { throw MarcoError.invalidFormat("ZIP 缺少中央目录尾记录") }

        let totalEntries = readU16(eocd + 10)
        let cdSize = Int(readU32(eocd + 12))
        let cdOffset = Int(readU32(eocd + 16))
        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= bytes.count else {
            throw MarcoError.invalidFormat("ZIP 中央目录边界无效")
        }

        var results: [String: Data] = [:]
        var cursor = cdOffset
        for _ in 0..<totalEntries {
            guard cursor + 46 <= cdOffset + cdSize,
                  bytes[cursor] == 0x50, bytes[cursor + 1] == 0x4B,
                  bytes[cursor + 2] == 0x01, bytes[cursor + 3] == 0x02
            else {
                throw MarcoError.invalidFormat("ZIP 中央目录记录无效")
            }
            let method = readU16(cursor + 10)
            let expectedCrc = readU32(cursor + 16)
            let compSize = Int(readU32(cursor + 20))
            let uncompSize = Int(readU32(cursor + 24))
            let nameLen = readU16(cursor + 28)
            let extraLen = readU16(cursor + 30)
            let commentLen = readU16(cursor + 32)
            let localHeaderOff = Int(readU32(cursor + 42))

            guard cursor + 46 + nameLen + extraLen + commentLen <= cdOffset + cdSize else {
                throw MarcoError.invalidFormat("ZIP 条目长度无效")
            }
            let nameData = Data(bytes[(cursor + 46)..<(cursor + 46 + nameLen)])
            let entryName = String(decoding: nameData, as: UTF8.self)
            cursor += 46 + nameLen + extraLen + commentLen

            guard wantedNames.contains(entryName) else { continue }
            guard results[entryName] == nil else {
                throw MarcoError.invalidFormat("ZIP 包含重复的条目：\(entryName)")
            }
            guard uncompSize <= maxDexBytes, compSize >= 0,
                  localHeaderOff >= 0, localHeaderOff + 30 <= bytes.count,
                  bytes[localHeaderOff] == 0x50, bytes[localHeaderOff + 1] == 0x4B,
                  bytes[localHeaderOff + 2] == 0x03, bytes[localHeaderOff + 3] == 0x04
            else {
                throw MarcoError.invalidFormat("ZIP 本地文件头无效")
            }
            let localNameLen = readU16(localHeaderOff + 26)
            let localExtraLen = readU16(localHeaderOff + 28)
            let dataStart = localHeaderOff + 30 + localNameLen + localExtraLen
            guard dataStart + compSize <= bytes.count else {
                throw MarcoError.invalidFormat("ZIP 压缩数据越界")
            }
            let slice = Data(bytes[dataStart..<(dataStart + compSize)])
            let extracted: Data
            if method == 0 {
                extracted = slice
            } else if method == 8 {
                guard let inflated = ConfigDecoder.decompressDeflate(slice) else {
                    throw MarcoError.invalidFormat("ZIP Deflate 解压失败")
                }
                extracted = inflated
            } else {
                throw MarcoError.invalidFormat("不支持的 ZIP 压缩方式：\(method)")
            }
            guard extracted.count == uncompSize, crc32(extracted) == expectedCrc else {
                throw MarcoError.invalidFormat("ZIP 条目 CRC32 校验失败")
            }
            results[entryName] = extracted
        }
        return results
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                let mask = UInt32(bitPattern: -Int32(crc & 1))
                crc = (crc >> 1) ^ (0xEDB8_8320 & mask)
            }
        }
        return ~crc
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Data-only catalogue adapter for `csp_Wogg` / `csp_WoggGuard` sources.
/// Never embeds hardcoded mirror domains; obtains origins strictly from user-configured
/// `site.ext["siteUrl"]` or static data extraction of `site.pluginReference` JAR/DEX bytes.
public final class WoggSource: @unchecked Sendable {
    public typealias BytesFetcher = @Sendable (_ url: String, _ headers: [String: String]) async throws -> Data

    public static let shared = WoggSource()

    public static let categories: [CmsCategory] = [
        CmsCategory(id: "1", name: "电影"),
        CmsCategory(id: "2", name: "剧集"),
        CmsCategory(id: "44", name: "臻彩"),
        CmsCategory(id: "6", name: "短漫剧"),
        CmsCategory(id: "3", name: "动漫"),
        CmsCategory(id: "4", name: "综艺"),
        CmsCategory(id: "46", name: "纪录片"),
        CmsCategory(id: "5", name: "音乐"),
    ]

    public static let filterGroups: [String: [CmsFilterGroup]] = {
        func dimension(key: String, name: String, values: [String]) -> CmsFilterGroup {
            var opts = [CmsFilterOption(name: "全部", value: "")]
            opts.append(contentsOf: values.map { CmsFilterOption(name: $0, value: $0) })
            return CmsFilterGroup(key: key, name: name, options: opts)
        }
        let years = dimension(key: "11", name: "年代", values: (2011...2026).reversed().map(String.init))
        let areas = dimension(key: "1", name: "地区", values: [
            "中国大陆", "中国香港", "中国台湾", "美国", "韩国", "日本",
            "西班牙", "泰国", "法国", "英国", "德国", "印度", "其他",
        ])
        let genres = dimension(key: "3", name: "类型", values: [
            "喜剧", "爱情", "动作", "恐怖", "科幻", "剧情", "犯罪", "奇幻",
            "战争", "悬疑", "武侠", "冒险", "古装", "历史", "惊悚",
        ])
        let shortGenres = dimension(key: "3", name: "类型", values: [
            "男频", "女频", "都市", "甜宠", "年代", "穿越", "古装", "亲情",
            "奇幻", "萌宝", "重生", "冒险", "逆袭", "虐恋", "复仇", "修仙", "鉴宝",
        ])
        var letters = (65...90).compactMap { UnicodeScalar($0).map(String.init) }
        letters.append("0-9")
        let letterDim = dimension(key: "5", name: "字母", values: letters)

        return [
            "1": [genres, years, areas],
            "2": [genres, years, areas],
            "44": [genres, years, areas],
            "3": [years, areas],
            "4": [years, areas],
            "46": [years],
            "6": [shortGenres, years],
            "5": [letterDim],
        ]
    }()

    private static let supportedApiRegex = try! NSRegularExpression(
        pattern: #"^csp_wogg(?:guard)?$"#,
        options: [.caseInsensitive]
    )

    private struct CachedConfig {
        let value: WoggPluginConfiguration
        let expiresAt: Date
    }

    private let httpClient: ResilientHttpClient
    private let cloudShareClient: CloudShareClient
    private let cacheLock = NSLock()
    private var configCache: [String: CachedConfig] = [:]
    private var selectedOrigins: [String: String] = [:]

    public init(
        httpClient: ResilientHttpClient = .shared,
        cloudShareClient: CloudShareClient? = nil
    ) {
        self.httpClient = httpClient
        self.cloudShareClient = cloudShareClient ?? CloudShareClient(httpClient: httpClient)
    }

    public static func supports(_ site: CmsSite) -> Bool {
        guard site.type == 3 else { return false }
        let candidates = CmsSite.cspVariantCandidates(site.api)
        guard candidates.contains(where: { candidate in
            supportedApiRegex.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)) != nil
        }) else {
            return false
        }
        if !site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        let extTrim = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extTrim.isEmpty,
           let data = ConfigDecoder.stripJsonComments(extTrim).data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let siteUrl = obj["siteUrl"] as? String,
           !siteUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return true
        }
        return false
    }

    // MARK: - 12-Slot `vodshow` Builder

    public static func buildVodShowPath(
        categoryId: String,
        page: Int,
        filters: [String: String] = [:]
    ) throws -> String {
        let cleanCat = categoryId.trimmingCharacters(in: .whitespacesAndNewlines)
        let numericCat = cleanCat.allSatisfy(\.isNumber) && !cleanCat.isEmpty
        guard page >= 1, numericCat else {
            throw MarcoError.invalidFormat("玩偶分类或页码无效")
        }
        var slots = [String](repeating: "", count: 12)
        slots[0] = cleanCat
        slots[8] = "\(page)"

        let friendlySlotMap: [String: Int] = [
            "area": 1,
            "by": 2,
            "class": 3,
            "lang": 4,
            "letter": 5,
            "year": 11,
        ]
        for (rawKey, rawVal) in filters {
            let trimmedVal = rawVal.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedVal.isEmpty || trimmedVal == "全部" { continue }
            let slot: Int
            if let explicit = Int(rawKey) {
                slot = explicit
            } else if let mapped = friendlySlotMap[rawKey.lowercased()] {
                slot = mapped
            } else {
                continue
            }
            guard (0...11).contains(slot) else {
                throw MarcoError.invalidFormat("玩偶筛选项无效")
            }
            slots[slot] = queryEncode(trimmedVal)
        }
        return "vodshow/\(slots.joined(separator: "-")).html"
    }

    // MARK: - Catalogue Operations

    public func homeContent(
        site: CmsSite,
        fetchText: CspTextFetcher,
        fetchBytes: BytesFetcher? = nil
    ) async throws -> SiteHomePayload {
        let (html, baseUrl) = try await fetchWoggPage(site: site, path: "", fetchText: fetchText, fetchBytes: fetchBytes)
        let listing = Self.parseListing(html: html, baseUrl: baseUrl, isSearch: false, page: 1)
        let withFilters = CmsListing(
            page: listing.page,
            pageCount: listing.pageCount,
            videos: listing.videos,
            sourceFiltered: false,
            filters: Self.filterGroups
        )
        return SiteHomePayload(categories: Self.categories, listing: withFilters)
    }

    public func categoryContent(
        site: CmsSite,
        categoryId: String,
        page: Int = 1,
        filters: [String: String] = [:],
        fetchText: CspTextFetcher,
        fetchBytes: BytesFetcher? = nil
    ) async throws -> CmsListing {
        let path = try Self.buildVodShowPath(categoryId: categoryId, page: max(1, page), filters: filters)
        let (html, baseUrl) = try await fetchWoggPage(site: site, path: path, fetchText: fetchText, fetchBytes: fetchBytes)
        let listing = Self.parseListing(html: html, baseUrl: baseUrl, isSearch: false, page: max(1, page))
        let hasActiveFilter = filters.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0 != "全部" }
        return CmsListing(
            page: listing.page,
            pageCount: listing.pageCount,
            videos: listing.videos,
            sourceFiltered: hasActiveFilter,
            filters: Self.filterGroups
        )
    }

    public func searchContent(
        site: CmsSite,
        keyword: String,
        page: Int = 1,
        fetchText: CspTextFetcher,
        fetchBytes: BytesFetcher? = nil
    ) async throws -> [CmsVideo] {
        if page > 1 { return [] }
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let path = "vodsearch/-------------.html?wd=\(Self.queryEncode(trimmed))"
        let (html, baseUrl) = try await fetchWoggPage(site: site, path: path, fetchText: fetchText, fetchBytes: fetchBytes)
        return Self.parseListing(html: html, baseUrl: baseUrl, isSearch: true, page: 1).videos
    }

    public func detailContent(
        site: CmsSite,
        video: CmsVideo,
        fetchText: CspTextFetcher,
        fetchBytes: BytesFetcher? = nil,
        expandShares: Bool = true,
        allowDetailRecovery: Bool = true,
        storage: IOSStorageManager? = nil
    ) async throws -> CmsVideo {
        let numericId = Self.extractNumericDetailId(video.id)
        if numericId.isEmpty {
            if allowDetailRecovery && !video.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return try await recoverDetail(site: site, video: video, fetchText: fetchText, fetchBytes: fetchBytes, expandShares: expandShares, storage: storage)
            }
            throw MarcoError.invalidFormat("玩偶详情编号无效")
        }

        let path = "voddetail/\(numericId).html"
        let pageHtml: String
        let baseUrl: URL
        do {
            (pageHtml, baseUrl) = try await fetchWoggPage(site: site, path: path, fetchText: fetchText, fetchBytes: fetchBytes)
        } catch {
            if allowDetailRecovery && !video.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return try await recoverDetail(site: site, video: video, fetchText: fetchText, fetchBytes: fetchBytes, expandShares: expandShares, storage: storage)
            }
            throw error
        }

        let parsed = Self.parseDetailHtml(html: pageHtml, baseUrl: baseUrl, id: numericId)
        let expectedTitle = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedYear = Self.cleanYear(video.year)
        let actualYear = Self.cleanYear(parsed.video.year)

        if !expectedTitle.isEmpty {
            let titleMismatch = !Self.sameTitle(expected: expectedTitle, actual: parsed.video.title, year: expectedYear)
            let yearMismatch = !expectedYear.isEmpty && !actualYear.isEmpty && expectedYear != actualYear
            if titleMismatch || yearMismatch {
                if allowDetailRecovery {
                    return try await recoverDetail(site: site, video: video, fetchText: fetchText, fetchBytes: fetchBytes, expandShares: expandShares, storage: storage)
                }
                throw MarcoError.networkFailure("原站影片与观看记录不一致，请重新搜索选择")
            }
        }

        var lines: [CmsLine] = []
        var warnings: [String] = []

        if expandShares {
            let client = self.cloudShareClient
            let jobs = parsed.shareJobs
            var orderedLines = [CmsLine?](repeating: nil, count: jobs.count)
            var orderedWarnings = [[String]](repeating: [], count: jobs.count)

            await withTaskGroup(of: (Int, CmsLine?, [String]).self) { group in
                var nextIndex = 0
                let concurrency = min(3, jobs.count)
                for _ in 0..<concurrency {
                    let idx = nextIndex
                    nextIndex += 1
                    let job = jobs[idx]
                    group.addTask {
                        await Self.expandSingleShareJob(index: idx, shareUrl: job.shareUrl, label: job.label, client: client, storage: storage)
                    }
                }
                while let (idx, line, jobWarnings) = await group.next() {
                    orderedLines[idx] = line
                    orderedWarnings[idx] = jobWarnings
                    if nextIndex < jobs.count && !Task.isCancelled {
                        let submitIdx = nextIndex
                        nextIndex += 1
                        let job = jobs[submitIdx]
                        group.addTask {
                            await Self.expandSingleShareJob(index: submitIdx, shareUrl: job.shareUrl, label: job.label, client: client, storage: storage)
                        }
                    }
                }
            }
            try Task.checkCancellation()
            var successWarnings: [String] = []
            var failureWarnings: [String] = []
            for idx in 0..<jobs.count {
                if let line = orderedLines[idx] {
                    lines.append(line)
                    successWarnings.append(contentsOf: orderedWarnings[idx])
                } else {
                    failureWarnings.append(contentsOf: orderedWarnings[idx])
                }
            }
            warnings = lines.isEmpty ? failureWarnings : successWarnings
        } else {
            for job in parsed.shareJobs {
                guard let share = job.shareUrl else {
                    warnings.append("\(job.label)：原分享地址或提取码不明确")
                    continue
                }
                let epName = parsed.video.title.isEmpty ? "原画播放" : parsed.video.title
                lines.append(CmsLine(
                    name: job.label,
                    episodes: [CmsEpisode(name: epName, url: "mmshare://\(share)")]
                ))
            }
        }

        if lines.isEmpty {
            let allDeadOrEmpty = !warnings.isEmpty && warnings.allSatisfy { msg in
                msg.contains("目录为空") || msg.contains("已取消或已失效") || msg.contains("仅含压缩包")
            }
            if parsed.isUpcoming && (parsed.shareJobs.isEmpty || allDeadOrEmpty) {
                throw MarcoError.networkFailure("该影片暂未上线（敬请期待），原站暂无可用正片分享")
            }
            if parsed.shareJobs.isEmpty {
                throw MarcoError.networkFailure("玩偶原站尚未提供此片分享")
            }
            if allDeadOrEmpty {
                throw MarcoError.networkFailure("原站网盘分享链接已失效或目录为空，请尝试搜索其他片源")
            }
            throw MarcoError.networkFailure("玩偶原网盘分享暂不可用，请检查网盘登录或分享状态")
        }

        return CmsVideo(
            id: numericId,
            title: parsed.video.title.isEmpty ? video.title : parsed.video.title,
            poster: parsed.video.poster.isEmpty ? video.poster : parsed.video.poster,
            remarks: parsed.video.remarks.isEmpty ? video.remarks : parsed.video.remarks,
            year: parsed.video.year.isEmpty ? video.year : parsed.video.year,
            area: parsed.video.area.isEmpty ? video.area : parsed.video.area,
            actor: parsed.video.actor.isEmpty ? video.actor : parsed.video.actor,
            director: parsed.video.director.isEmpty ? video.director : parsed.video.director,
            description: parsed.video.description.isEmpty ? video.description : parsed.video.description,
            tag: video.tag,
            doubanScore: video.doubanScore,
            rtScore: video.rtScore,
            lines: lines,
            sourceWarnings: warnings
        )
    }

    private static func expandSingleShareJob(
        index: Int,
        shareUrl: String?,
        label: String,
        client: CloudShareClient,
        storage: IOSStorageManager? = nil
    ) async -> (Int, CmsLine?, [String]) {
        guard let share = shareUrl else {
            return (index, nil, ["\(label)：原分享地址或提取码不明确，请检查原站分享信息"])
        }
        let cookieProvider: ((String) -> String?)? = storage.map { store in
            { provider in
                let credential = store.netdiskCredential(for: provider)
                return credential.isEmpty ? nil : credential
            }
        }
        do {
            let listed = try await client.listShare(rawUrl: share, cookieProvider: cookieProvider)
            let episodes = client.toEpisodes(listed)
            if episodes.isEmpty {
                return (index, nil, ["\(label)：该网盘分享目录为空"])
            }
            let jobWarnings = listed.warnings.map { "\(label)：\($0)" }
            return (index, CmsLine(name: label, episodes: episodes), jobWarnings)
        } catch {
            let text = error.localizedDescription
            let message: String
            if text.contains("仅含压缩包") {
                message = "该网盘分享内仅含压缩包，暂无可直播视频"
            } else if text.contains("已取消或已失效") || text.contains("404") {
                message = "该网盘分享链接已取消或已失效"
            } else {
                message = "原网盘分享暂不可用，请检查网盘登录或分享状态"
            }
            return (index, nil, ["\(label)：\(message)"])
        }
    }

    private func recoverDetail(
        site: CmsSite,
        video: CmsVideo,
        fetchText: CspTextFetcher,
        fetchBytes: BytesFetcher?,
        expandShares: Bool,
        storage: IOSStorageManager? = nil
    ) async throws -> CmsVideo {
        let searchResults = try await searchContent(
            site: site,
            keyword: video.title,
            page: 1,
            fetchText: fetchText,
            fetchBytes: fetchBytes
        )
        let expectedYear = Self.cleanYear(video.year)
        let candidates = searchResults.filter { item in
            let itemYear = Self.cleanYear(item.year)
            return Self.sameTitle(expected: video.title, actual: item.title, year: expectedYear)
                && (expectedYear.isEmpty || itemYear.isEmpty || expectedYear == itemYear)
        }
        guard candidates.count == 1, let matched = candidates.first else {
            throw MarcoError.networkFailure("旧版影片编号已失效，原站未找到唯一对应条目，请在当前源重新搜索选择")
        }
        var recovered = try await detailContent(
            site: site,
            video: matched,
            fetchText: fetchText,
            fetchBytes: fetchBytes,
            expandShares: expandShares,
            allowDetailRecovery: false,
            storage: storage
        )
        recovered.sourceWarnings.append("观看记录：已重新匹配原站影片，请重新选择原文件播放")
        return recovered
    }

    // MARK: - Label Normalization

    public static func normalizeCachedVideoLabels(site: CmsSite, video: CmsVideo) -> CmsVideo {
        guard supports(site) else { return video }
        var changed = false
        var updatedLines: [CmsLine] = []
        for (index, line) in video.lines.enumerated() {
            let providers = Set(line.episodes.compactMap { CloudShareUrlNormalizer.extendedCloudProviderForUrl($0.url) })
            var name = line.name
            if providers.count == 1, let provider = providers.first {
                let claimed = labelProviders(name)
                if !claimed.isEmpty && (claimed.count != 1 || !claimed.contains(provider)) {
                    let ordinal = firstMatchGroup(in: name, pattern: #"\s+(\d+)$"#, group: 1) ?? "\(index + 1)"
                    name = "\(providerDisplayLabel(provider)) \(ordinal)"
                }
            }
            if name != line.name { changed = true }
            updatedLines.append(name == line.name ? line : CmsLine(id: line.id, name: name, episodes: line.episodes))
        }
        guard changed else { return video }
        var copy = video
        copy.lines = updatedLines
        return copy
    }

    // MARK: - Configuration & Origin Resolution

    private func resolveConfiguration(
        site: CmsSite,
        fetchBytes: BytesFetcher?
    ) async throws -> WoggPluginConfiguration {
        let extTrim = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extTrim.isEmpty,
           let data = ConfigDecoder.stripJsonComments(extTrim).data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let siteUrl = (obj["siteUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !siteUrl.isEmpty
        {
            let cleanOrigin = try Self.validateOriginUrl(siteUrl)
            return WoggPluginConfiguration(origins: [cleanOrigin.absoluteString], userAgent: "Mozilla/5.0")
        }

        let scope = Self.siteScopeKey(site)
        cacheLock.lock()
        if let cached = configCache[scope], Date() < cached.expiresAt {
            cacheLock.unlock()
            return cached.value
        }
        cacheLock.unlock()

        let declaration = site.pluginReference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !declaration.isEmpty else {
            throw MarcoError.invalidFormat("玩偶源需要原订阅插件或明确的 siteUrl")
        }

        let jarFetcher: CspBytesFetcher = { [httpClient, fetchBytes] urlStr, headers in
            if let customFetchBytes = fetchBytes {
                return try await customFetchBytes(urlStr, headers)
            }
            guard let jarUrl = URL(string: urlStr),
                  let scheme = jarUrl.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  let host = jarUrl.host, !host.isEmpty,
                  jarUrl.user == nil, jarUrl.password == nil
            else {
                throw MarcoError.invalidFormat("玩偶源需要原订阅插件或明确的 siteUrl")
            }
            var req = URLRequest(url: jarUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
            req.httpMethod = "GET"
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            let (data, http, _) = try await httpClient.send(req)
            guard (200...299).contains(http.statusCode) else {
                throw MarcoError.networkFailure("下载玩偶插件失败（HTTP \(http.statusCode)）")
            }
            return data
        }

        let fetched = try await JarDexAnalyzer.fetchJarBytes(
            reference: declaration,
            headers: site.headers,
            fetcher: jarFetcher
        )
        let bytes = fetched.data

        let extracted = try WoggPluginConfiguration.extract(from: bytes)
        cacheLock.lock()
        if configCache.count >= 32, let firstKey = configCache.keys.first {
            configCache.removeValue(forKey: firstKey)
        }
        configCache[scope] = CachedConfig(value: extracted, expiresAt: Date().addingTimeInterval(300))
        cacheLock.unlock()
        return extracted
    }

    private func fetchWoggPage(
        site: CmsSite,
        path: String,
        fetchText: CspTextFetcher,
        fetchBytes: BytesFetcher?
    ) async throws -> (html: String, baseUrl: URL) {
        let config = try await resolveConfiguration(site: site, fetchBytes: fetchBytes)
        let scope = Self.siteScopeKey(site)

        var orderedOrigins: [String] = []
        var seen = Set<String>()
        func addOrigin(_ o: String) {
            if seen.insert(o).inserted { orderedOrigins.append(o) }
        }
        cacheLock.lock()
        if let sticky = selectedOrigins[scope] { addOrigin(sticky) }
        cacheLock.unlock()
        for o in config.origins {
            if o.lowercased().hasPrefix("http://"), var comps = URLComponents(string: o) {
                comps.scheme = "https"
                if let httpsStr = comps.string { addOrigin(httpsStr) }
            }
        }
        for o in config.origins { addOrigin(o) }

        for originStr in orderedOrigins {
            try Task.checkCancellation()
            guard let originUrl = try? Self.validateOriginUrl(originStr),
                  let targetUrl = URL(string: path.isEmpty ? originUrl.absoluteString : path, relativeTo: originUrl)?.absoluteURL
            else { continue }
            do {
                let body = try await fetchText(targetUrl.absoluteString, ["User-Agent": config.userAgent])
                if body.utf8.count > 2 * 1024 * 1024 { continue }
                guard Self.looksLikeWoggHtml(body) else { continue }
                cacheLock.lock()
                if selectedOrigins.count >= 32 && selectedOrigins[scope] == nil, let first = selectedOrigins.keys.first {
                    selectedOrigins.removeValue(forKey: first)
                }
                selectedOrigins[scope] = originStr
                cacheLock.unlock()
                return (body, targetUrl)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }
        throw MarcoError.networkFailure("玩偶原站暂时无法访问，请稍后重试或更新原订阅")
    }

    // MARK: - HTML Parsers

    public static func parseListing(
        html: String,
        baseUrl: URL,
        isSearch: Bool,
        page: Int = 1
    ) -> CmsListing {
        var videos: [CmsVideo] = []
        var seen = Set<String>()

        let blockPattern = isSearch
            ? #"<div\b[^>]*class=["'][^"']*module-search-item[^"']*["'][^>]*>([\s\S]*?)(?=<div\b[^>]*class=["'][^"']*module-search-item|$)"#
            : #"<div\b[^>]*class=["'][^"']*module-item\b[^"']*["'][^>]*>([\s\S]*?)(?=<div\b[^>]*class=["'][^"']*module-item\b|$)"#

        if let blockRe = try? NSRegularExpression(pattern: blockPattern, options: [.caseInsensitive]) {
            let matches = blockRe.matches(in: html, range: NSRange(html.startIndex..., in: html))
            for m in matches {
                guard let r = Range(m.range(at: 1), in: html) else { continue }
                let block = String(html[r])
                guard let id = firstMatchGroup(in: block, pattern: #"/voddetail/(\d+)\.html"#, group: 1),
                      seen.insert(id).inserted
                else { continue }

                var title = ""
                if isSearch {
                    title = cleanHtmlText(firstMatchGroup(in: block, pattern: #"<h3[^>]*>[\s\S]*?<a[^>]*>([\s\S]*?)</a>"#, group: 1) ?? "")
                }
                if title.isEmpty {
                    title = cleanHtmlText(firstMatchGroup(in: block, pattern: #"<a\b[^>]*href=["'][^"']*/voddetail/\d+\.html[^"']*["'][^>]*title=["']([^"']+)["']"#, group: 1) ?? "")
                }
                if title.isEmpty {
                    title = cleanHtmlText(firstMatchGroup(in: block, pattern: #"<a\b[^>]*title=["']([^"']+)["'][^>]*href=["'][^"']*/voddetail/\d+\.html"#, group: 1) ?? "")
                }
                if title.isEmpty {
                    title = cleanHtmlText(firstMatchGroup(in: block, pattern: #"<img\b[^>]*alt=["']([^"']+)["']"#, group: 1) ?? "")
                }
                guard !title.isEmpty else { continue }

                let rawImg = WoggNetdiskSource.extractLazyPosterRaw(from: block)
                let poster = resolveWoggImage(rawImg, base: baseUrl)

                let remarksPattern = isSearch
                    ? #"<a\b[^>]*class=["'][^"']*video-serial[^"']*["'][^>]*>([\s\S]*?)</a>"#
                    : #"<div\b[^>]*class=["'][^"']*module-item-(?:text|note)[^"']*["'][^>]*>([\s\S]*?)</div>"#
                let remarks = cleanHtmlText(firstMatchGroup(in: block, pattern: remarksPattern, group: 1) ?? "")
                let year = cleanYear(cleanHtmlText(firstMatchGroup(in: block, pattern: #"<div\b[^>]*class=["'][^"']*module-item-caption[^"']*["'][^>]*>[\s\S]*?<span[^>]*>([\s\S]*?)</span>"#, group: 1) ?? ""))

                videos.append(CmsVideo(id: id, title: title, poster: poster, remarks: remarks, year: year))
            }
        }

        // Fallback generic anchor scan if site changed wrapper classes
        if videos.isEmpty,
           let linkRe = try? NSRegularExpression(
               pattern: #"<a\b[^>]*href=["']([^"']*/voddetail/(\d+)\.html[^"']*)["'][^>]*title=["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#,
               options: [.caseInsensitive]
           )
        {
            for m in linkRe.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let rId = Range(m.range(at: 2), in: html),
                      let rTitle = Range(m.range(at: 3), in: html),
                      let rInner = Range(m.range(at: 4), in: html)
                else { continue }
                let id = String(html[rId])
                let title = cleanHtmlText(String(html[rTitle]))
                guard !title.isEmpty, seen.insert(id).inserted else { continue }
                let inner = String(html[rInner])
                let rawImg = WoggNetdiskSource.extractLazyPosterRaw(from: inner)
                videos.append(CmsVideo(id: id, title: title, poster: resolveWoggImage(rawImg, base: baseUrl)))
            }
        }

        let pageCount = parsePageCount(html: html, currentPage: max(1, page))
        return CmsListing(page: max(1, page), pageCount: pageCount, videos: videos)
    }

    public static func parseDetailHtml(
        html: String,
        baseUrl: URL,
        id: String
    ) -> (video: CmsVideo, shareJobs: [(shareUrl: String?, label: String)], isUpcoming: Bool) {
        let coverBlock = firstMatchGroup(in: html, pattern: #"<div\b[^>]*class=["'][^"']*video-cover[^"']*["'][^>]*>([\s\S]*?)</div>\s*</div>"#, group: 1) ?? html
        let coverAlt = cleanHtmlText(firstMatchGroup(in: coverBlock, pattern: #"<img\b[^>]*alt=["']([^"']+)["']"#, group: 1) ?? "")
        let h1Title = cleanHtmlText(firstMatchGroup(in: html, pattern: #"<h1\b[^>]*>([\s\S]*?)</h1>"#, group: 1) ?? "")
        let title = !coverAlt.isEmpty ? coverAlt : h1Title
        let rawPoster = WoggNetdiskSource.extractLazyPosterRaw(from: coverBlock)
        let poster = resolveWoggImage(rawPoster, base: baseUrl)

        var remarks = ""
        var director = ""
        var actor = ""
        var year = ""
        var description = ""

        if let rowRe = try? NSRegularExpression(
            pattern: #"<div\b[^>]*class=["'][^"']*video-info-items[^"']*["'][^>]*>[\s\S]*?<span\b[^>]*class=["'][^"']*video-info-itemtitle[^"']*["'][^>]*>([\s\S]*?)</span>[\s\S]*?<div\b[^>]*class=["'][^"']*video-info-item[^"']*["'][^>]*>([\s\S]*?)</div>"#,
            options: [.caseInsensitive]
        ) {
            for m in rowRe.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let rL = Range(m.range(at: 1), in: html),
                      let rV = Range(m.range(at: 2), in: html)
                else { continue }
                let label = cleanHtmlText(String(html[rL]))
                let val = cleanHtmlText(String(html[rV])).replacingOccurrences(of: "[收起部分]", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                switch label {
                case "备注：": remarks = val
                case "导演：": director = val
                case "主演：": actor = val
                case "年代：", "年份：": if year.isEmpty { year = cleanYear(val) }
                case "剧情：": description = val
                default: break
                }
            }
        }
        if year.isEmpty,
           let auxBlock = firstMatchGroup(in: html, pattern: #"<div\b[^>]*class=["'][^"']*video-info-aux[^"']*["'][^>]*>([\s\S]*?)</div>"#, group: 1)
        {
            year = firstMatchGroup(in: auxBlock, pattern: #"\b((?:19|20)\d{2})\b"#, group: 1) ?? ""
        }

        // Extract tab labels
        var tabLabels: [String] = []
        if let tabRe = try? NSRegularExpression(
            pattern: #"<div\b[^>]*class=["'][^"']*downtab-item[^"']*["'][^>]*>([\s\S]*?)</div>"#,
            options: [.caseInsensitive]
        ) {
            for m in tabRe.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                if let r = Range(m.range(at: 1), in: html) {
                    let raw = cleanHtmlText(String(html[r]))
                    let stripped = raw.replacingOccurrences(of: #"\s*\d+$"#, with: "", options: .regularExpression)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    tabLabels.append(stripped)
                }
            }
        }

        // Extract data-clipboard-text links with surrounding HTML ranges for adjacent passcode lookup
        var rawClipboards: [(text: String, range: Range<String.Index>)] = []
        if let clipRe = try? NSRegularExpression(
            pattern: #"data-clipboard-text=["']([^"']+)["']"#,
            options: [.caseInsensitive]
        ) {
            for m in clipRe.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                if let r = Range(m.range(at: 1), in: html),
                   let fullR = Range(m.range, in: html)
                {
                    let text = cleanHtmlText(String(html[r]))
                    if !text.isEmpty { rawClipboards.append((text, fullR)) }
                }
            }
        }

        func baseShareDedupKey(_ urlStr: String) -> String {
            guard var comps = URLComponents(string: urlStr) else {
                return urlStr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
            comps.query = nil
            comps.fragment = nil
            return (comps.string ?? urlStr).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }

        func adjacentPasscodeContext(around matchRange: Range<String.Index>) -> String {
            let beforeStart = html.index(matchRange.lowerBound, offsetBy: -180, limitedBy: html.startIndex) ?? html.startIndex
            var beforeSlice = String(html[beforeStart..<matchRange.lowerBound])
            let beforeBoundaries = ["</div>", "</li>", "</tr>", "</p>", "</a>", "http://", "https://"]
            var bestBeforeCut: String.Index?
            for token in beforeBoundaries {
                if let r = beforeSlice.range(of: token, options: [.backwards, .caseInsensitive]) {
                    if bestBeforeCut == nil || r.upperBound > bestBeforeCut! {
                        bestBeforeCut = r.upperBound
                    }
                }
            }
            if let cut = bestBeforeCut {
                beforeSlice = String(beforeSlice[cut...])
            }

            let afterEnd = html.index(matchRange.upperBound, offsetBy: 180, limitedBy: html.endIndex) ?? html.endIndex
            var afterSlice = String(html[matchRange.upperBound..<afterEnd])
            let afterBoundaries = ["</div>", "</li>", "</tr>", "</p>", "data-clipboard-text", "http://", "https://"]
            var bestAfterCut: String.Index?
            for token in afterBoundaries {
                if let r = afterSlice.range(of: token, options: [.caseInsensitive]) {
                    if bestAfterCut == nil || r.lowerBound < bestAfterCut! {
                        bestAfterCut = r.lowerBound
                    }
                }
            }
            if let cut = bestAfterCut {
                afterSlice = String(afterSlice[..<cut])
            }

            let cleanAfter = cleanHtmlText(afterSlice)
            let cleanBefore = cleanHtmlText(beforeSlice)
            return [cleanAfter, cleanBefore].filter { !$0.isEmpty }.joined(separator: " ")
        }

        var jobs: [(shareUrl: String?, label: String)] = []
        var seenExact = Set<String>()
        var baseKeyToJobIndex: [String: Int] = [:]
        var ordinal = 0

        for (rowIdx, entry) in rawClipboards.enumerated() {
            let raw = entry.text
            var normalized: String? = (try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(raw, strictClipboard: true))
            if let norm = normalized, CloudShareUrlNormalizer.extractPasscode(from: norm) == nil {
                let adj = adjacentPasscodeContext(around: entry.range)
                if !adj.isEmpty {
                    let enriched = CloudShareUrlNormalizer.attachPasscodeIfMissing(norm, context: adj)
                    if enriched != norm {
                        normalized = (try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(enriched, strictClipboard: false)) ?? enriched
                    }
                }
            }
            let dedupKey = normalized ?? raw
            guard seenExact.insert(dedupKey).inserted else { continue }
            if let norm = normalized {
                let baseKey = baseShareDedupKey(norm)
                if let existingIdx = baseKeyToJobIndex[baseKey] {
                    if let existingUrl = jobs[existingIdx].shareUrl,
                       CloudShareUrlNormalizer.extractPasscode(from: existingUrl) == nil,
                       CloudShareUrlNormalizer.extractPasscode(from: norm) != nil
                    {
                        jobs[existingIdx].shareUrl = norm
                    }
                    continue
                }
                baseKeyToJobIndex[baseKey] = jobs.count
            }
            ordinal += 1

            var label = (tabLabels.count == rawClipboards.count) ? tabLabels[rowIdx] : ""
            let provider = CloudShareUrlNormalizer.extendedCloudProviderForShare(normalized ?? raw)
            let claimed = labelProviders(label)
            if label.isEmpty || (provider != nil && !claimed.isEmpty && (claimed.count != 1 || !claimed.contains(provider!))) {
                label = providerDisplayLabel(provider)
            }
            jobs.append((normalized, "\(label) \(ordinal)"))
        }

        // Also scan `<a href="...">` cloud share links and extract passcodes from anchor text / adjacent siblings
        if let anchorRe = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href=["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) {
            for m in anchorRe.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let hrefRange = Range(m.range(at: 1), in: html),
                      let textRange = Range(m.range(at: 2), in: html),
                      let fullRange = Range(m.range, in: html)
                else { continue }
                let cleanHref = String(html[hrefRange])
                    .replacingOccurrences(of: "&amp;", with: "&")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanHref.isEmpty,
                      var normalized = (try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(cleanHref, strictClipboard: false)) ?? nil,
                      let provider = CloudShareUrlNormalizer.extendedCloudProviderForShare(normalized)
                else { continue }

                let anchorText = cleanHtmlText(String(html[textRange]))
                if CloudShareUrlNormalizer.extractPasscode(from: normalized) == nil {
                    let contextCandidates = [anchorText, adjacentPasscodeContext(around: fullRange)]
                    for ctx in contextCandidates where !ctx.isEmpty {
                        let enriched = CloudShareUrlNormalizer.attachPasscodeIfMissing(normalized, context: ctx)
                        if enriched != normalized {
                            normalized = (try? CloudShareUrlNormalizer.normalizeExtendedCloudShareUrl(enriched, strictClipboard: false)) ?? enriched
                            break
                        }
                    }
                }

                let baseKey = baseShareDedupKey(normalized)
                if let existingIdx = baseKeyToJobIndex[baseKey] {
                    if let existingUrl = jobs[existingIdx].shareUrl,
                       CloudShareUrlNormalizer.extractPasscode(from: existingUrl) == nil,
                       CloudShareUrlNormalizer.extractPasscode(from: normalized) != nil
                    {
                        jobs[existingIdx].shareUrl = normalized
                    }
                    continue
                }
                guard seenExact.insert(normalized).inserted else { continue }
                baseKeyToJobIndex[baseKey] = jobs.count
                ordinal += 1
                let label = providerDisplayLabel(provider)
                jobs.append((normalized, "\(label) \(ordinal)"))
            }
        }

        let headerText = cleanHtmlText(firstMatchGroup(in: html, pattern: #"<div\b[^>]*class=["'][^"']*video-info-header[^"']*["'][^>]*>([\s\S]*?)</div>"#, group: 1) ?? "")
        let remarksBlob = "\(remarks) \(headerText)"
        let isUpcoming = ["敬请期待", "即将上映", "未上映", "未开播"].contains { remarksBlob.contains($0) }

        let video = CmsVideo(
            id: id,
            title: title,
            poster: poster,
            remarks: remarks,
            year: year,
            actor: actor,
            director: director,
            description: description
        )
        return (video, jobs, isUpcoming)
    }

    // MARK: - Internal Helpers

    private static func looksLikeWoggHtml(_ body: String) -> Bool {
        guard body.contains("玩偶") else { return false }
        let markers = ["module-item", "module-search-item", "video-info", "video-info-items", "id=\"search\"", "id='search'"]
        return markers.contains { body.contains($0) }
    }

    private static func validateOriginUrl(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = comps.host, !host.isEmpty,
              (comps.user ?? "").isEmpty,
              (comps.password ?? "").isEmpty,
              comps.query == nil,
              comps.fragment == nil
        else {
            throw MarcoError.invalidFormat("玩偶站点地址无效")
        }
        if !comps.path.hasSuffix("/") {
            comps.path += "/"
        }
        guard let url = comps.url else {
            throw MarcoError.invalidFormat("玩偶站点地址无效")
        }
        return url
    }

    private static func siteScopeKey(_ site: CmsSite) -> String {
        let joined = [
            site.subscriptionId,
            site.sourceKey,
            site.pluginReference,
            site.ext,
            site.isEffectivelyPrivate ? "1" : "0",
        ].joined(separator: "\u{1F}")
        return SHA256.hash(data: Data(joined.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func extractNumericDetailId(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed.allSatisfy(\.isNumber) {
            return trimmed
        }
        return firstMatchGroup(in: trimmed, pattern: #"/voddetail/(\d+)\.html"#, group: 1) ?? ""
    }

    private static func cleanYear(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return firstMatchGroup(in: t, pattern: #"^((?:19|20)\d{2})$"#, group: 1) ?? ""
    }

    private static func sameTitle(expected: String, actual: String, year: String) -> Bool {
        func identity(_ value: String, _ metaYear: String) -> (String, String) {
            var norm = value.lowercased()
                .replacingOccurrences(of: #"[\s:：·・,，.。\-—_《》<>（）()]"#, with: "", options: .regularExpression)
            let trailing = norm.count > 4
                ? (firstMatchGroup(in: norm, pattern: #"((?:19|20)\d{2})$"#, group: 1) ?? "")
                : ""
            let suffix = !cleanYear(metaYear).isEmpty ? cleanYear(metaYear) : trailing
            if !trailing.isEmpty && suffix == trailing {
                norm = String(norm.dropLast(4))
            }
            return (norm, suffix)
        }
        let a = identity(expected, year)
        let b = identity(actual, "")
        return !a.0.isEmpty && a.0 == b.0 && (a.1.isEmpty || b.1.isEmpty || a.1 == b.1)
    }

    private static func labelProviders(_ label: String) -> Set<String> {
        let lower = label.lowercased()
        var out = Set<String>()
        if let re = try? NSRegularExpression(pattern: #"(?:^|[^a-z])uc(?:[^a-z]|$)|优汐"#, options: [.caseInsensitive]),
           re.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)) != nil
        {
            out.insert("uc")
        }
        if lower.contains("夸克") || lower.contains("quark") || lower.contains("夸父") { out.insert("quark") }
        if lower.contains("百度") || lower.contains("baidu") || lower.contains("嘟嘟") { out.insert("baidu") }
        if lower.contains("阿里") || lower.contains("alipan") || lower.contains("aliyundrive") || lower.contains("阿狸") { out.insert("ali") }
        if lower.contains("115") { out.insert("115") }
        if lower.contains("迅雷") || lower.contains("xunlei") || lower.contains("thunder") { out.insert("xunlei") }
        if lower.contains("光鸭") || lower.contains("guangya") { out.insert("guangya") }
        if lower.contains("天翼") || lower.contains("tianyi") || lower.contains("189") { out.insert("tianyi") }
        if lower.contains("移动") || lower.contains("彩云") || lower.contains("和彩云") || lower.contains("yidong") || lower.contains("139") { out.insert("yidong") }
        if lower.contains("123云盘") || lower.contains("123 云盘") || lower.contains("123网盘") || lower.contains("123pan") || lower.contains("pan123") { out.insert("pan123") }
        if lower.contains("pikpak") { out.insert("pikpak") }
        return out
    }

    private static func providerDisplayLabel(_ provider: String?) -> String {
        switch provider {
        case "uc": return "UC网盘"
        case "quark": return "夸克网盘"
        case "baidu": return "百度网盘"
        case "ali": return "阿里云盘"
        case "115": return "115网盘"
        case "xunlei": return "迅雷云盘"
        case "guangya": return "光鸭云盘"
        case "tianyi": return "天翼云盘"
        case "yidong": return "中国移动云盘"
        case "pan123": return "123云盘"
        case "pikpak": return "PikPak"
        default: return "原站分享"
        }
    }

    private static func resolveWoggImage(_ raw: String, base: URL) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let cleaned = trimmed.hasPrefix("/db.php?url=") ? String(trimmed.dropFirst("/db.php?url=".count)) : trimmed
        return WoggNetdiskSource.resolvePosterUrl(cleaned, base: base)
    }

    private static func parsePageCount(html: String, currentPage: Int) -> Int {
        var count = currentPage
        if let re = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href=["']([^"']*)["'][^>]*>([\s\S]*?)</a>"#,
            options: [.caseInsensitive]
        ) {
            for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let rHref = Range(m.range(at: 1), in: html),
                      let rText = Range(m.range(at: 2), in: html)
                else { continue }
                let href = String(html[rHref])
                let text = cleanHtmlText(String(html[rText]))
                if let n = Int(text), n > count, n < 10_000 { count = n }
                if let vodShow = firstMatchGroup(in: href, pattern: #"/vodshow/([^/?#]+)\.html"#, group: 1) {
                    let slots = vodShow.split(separator: "-", omittingEmptySubsequences: false)
                    if slots.count == 12, let candidate = Int(slots[8]), candidate > count {
                        count = candidate
                    }
                }
            }
        }
        return count
    }

    private static func cleanHtmlText(_ raw: String) -> String {
        CmsParser.cleanHtml(raw)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func queryEncode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func firstMatchGroup(in text: String, pattern: String, group: Int) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              group < m.numberOfRanges,
              let r = Range(m.range(at: group), in: text)
        else { return nil }
        return String(text[r])
    }
}
