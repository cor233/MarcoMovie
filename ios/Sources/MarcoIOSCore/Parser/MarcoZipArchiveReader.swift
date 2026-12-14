// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Represents a single extracted regular file entry from a PKZIP archive.
public struct MarcoZipEntry: Sendable, Hashable {
    public let name: String
    public let compressionMethod: UInt16
    public let compressedSize: Int
    public let uncompressedSize: Int
    public let crc32: UInt32
    public let data: Data

    public init(
        name: String,
        compressionMethod: UInt16,
        compressedSize: Int,
        uncompressedSize: Int,
        crc32: UInt32,
        data: Data
    ) {
        self.name = name
        self.compressionMethod = compressionMethod
        self.compressedSize = compressedSize
        self.uncompressedSize = uncompressedSize
        self.crc32 = crc32
        self.data = data
    }
}

/// Pure-Swift, dependency-free PKZIP archive reader and deterministic writer.
/// Supports Stored (method 0) and Deflate (method 8) entries, IEEE CRC-32 validation,
/// path-traversal hardening, and bounded memory / entry caps.
public enum MarcoZipArchiveReader {
    private static let eocdMinLength = 22
    private static let eocdMaxSearchWindow = 65_557
    private static let centralDirHeaderSize = 46
    private static let localFileHeaderSize = 30
    private static let zip64Sentinel: UInt32 = 0xFFFF_FFFF

    private static let crc32Table: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for index in 0..<256 {
            var value = UInt32(index)
            for _ in 0..<8 {
                if (value & 1) != 0 {
                    value = 0xEDB8_8320 ^ (value >> 1)
                } else {
                    value >>= 1
                }
            }
            table[index] = value
        }
        return table
    }()

    /// Returns `true` when `data` begins with the PKZIP local file header magic (`PK\x03\x04`).
    public static func isZipData(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let start = data.startIndex
        return data[start] == 0x50
            && data[data.index(start, offsetBy: 1)] == 0x4B
            && data[data.index(start, offsetBy: 2)] == 0x03
            && data[data.index(start, offsetBy: 3)] == 0x04
    }

    /// Computes standard IEEE 802.3 CRC-32 checksum over `data`.
    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            let tableIndex = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crc32Table[tableIndex] ^ (crc >> 8)
        }
        return ~crc
    }

    /// Extracts all valid regular files from a PKZIP archive with strict security checks:
    /// - Parses EOCD (`PK\x05\x06`), Central Directory (`PK\x01\x02`), and Local File Headers (`PK\x03\x04`)
    /// - Supports Stored (`0`) and Deflate (`8`) compression methods
    /// - Rejects path traversal (`\0`, leading `/`, Windows drive prefixes, `..` segments)
    /// - Skips directories, `__MACOSX/`, `.DS_Store`, `Thumbs.db`, and AppleDouble `._*` metadata files
    /// - Enforces entry count, single-entry byte cap, total uncompressed byte cap, and CRC-32 integrity.
    public static func extractAll(
        from data: Data,
        maxEntries: Int = 256,
        maxSingleEntryBytes: Int = 16 * 1024 * 1024,
        maxTotalBytes: Int = 48 * 1024 * 1024
    ) throws -> [MarcoZipEntry] {
        let safeMaxEntries = max(1, maxEntries)
        let safeMaxSingle = max(1, maxSingleEntryBytes)
        let safeMaxTotal = max(safeMaxSingle, maxTotalBytes)

        let bytes = [UInt8](data)
        guard bytes.count >= eocdMinLength else {
            throw MarcoError.invalidFormat("ZIP 数据无效或长度不足")
        }

        func readU16(_ offset: Int) -> UInt16 {
            UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
        }

        func readU32(_ offset: Int) -> UInt32 {
            UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }

        // 1. Locate End of Central Directory (PK\x05\x06)
        let minEocdPos = max(0, bytes.count - eocdMaxSearchWindow)
        var eocdOffset: Int?
        var pos = bytes.count - eocdMinLength
        while pos >= minEocdPos {
            if bytes[pos] == 0x50
                && bytes[pos + 1] == 0x4B
                && bytes[pos + 2] == 0x05
                && bytes[pos + 3] == 0x06
            {
                let commentLen = Int(readU16(pos + 20))
                if pos + eocdMinLength + commentLen == bytes.count {
                    eocdOffset = pos
                    break
                }
            }
            pos -= 1
        }
        guard let eocd = eocdOffset else {
            throw MarcoError.invalidFormat("ZIP 缺少中央目录尾记录 (EOCD)")
        }

        let diskNumber = readU16(eocd + 4)
        let cdStartDisk = readU16(eocd + 6)
        guard diskNumber == cdStartDisk else {
            throw MarcoError.invalidFormat("暂不支持分卷 ZIP 压缩包")
        }

        let totalRecords = Int(readU16(eocd + 10))
        let cdSizeU32 = readU32(eocd + 12)
        let cdOffsetU32 = readU32(eocd + 16)
        guard cdSizeU32 != zip64Sentinel && cdOffsetU32 != zip64Sentinel else {
            throw MarcoError.invalidFormat("暂不支持 ZIP64 扩展格式")
        }

        let cdSize = Int(cdSizeU32)
        let cdOffset = Int(cdOffsetU32)
        guard cdOffset >= 0,
              cdSize >= 0,
              cdOffset <= bytes.count,
              cdSize <= bytes.count - cdOffset
        else {
            throw MarcoError.invalidFormat("ZIP 中央目录边界无效")
        }

        let maxScannedRecords = max(safeMaxEntries * 8, 4096)
        guard totalRecords <= maxScannedRecords else {
            throw MarcoError.invalidFormat("ZIP 中央目录条目过多（超过安全上限）")
        }

        let cdEnd = cdOffset + cdSize
        var cursor = cdOffset
        var entries: [MarcoZipEntry] = []
        entries.reserveCapacity(min(totalRecords, safeMaxEntries))
        var totalExtractedBytes = 0

        // 2. Walk Central Directory (PK\x01\x02)
        for _ in 0..<totalRecords {
            guard cursor <= cdEnd - centralDirHeaderSize,
                  bytes[cursor] == 0x50,
                  bytes[cursor + 1] == 0x4B,
                  bytes[cursor + 2] == 0x01,
                  bytes[cursor + 3] == 0x02
            else {
                throw MarcoError.invalidFormat("ZIP 中央目录记录签名或边界无效")
            }

            let generalFlags = readU16(cursor + 8)
            let method = readU16(cursor + 10)
            let expectedCrc = readU32(cursor + 16)
            let compSizeU32 = readU32(cursor + 20)
            let uncompSizeU32 = readU32(cursor + 24)
            let nameLen = Int(readU16(cursor + 28))
            let extraLen = Int(readU16(cursor + 30))
            let commentLen = Int(readU16(cursor + 32))
            let localHeaderOffU32 = readU32(cursor + 42)

            guard compSizeU32 != zip64Sentinel
                && uncompSizeU32 != zip64Sentinel
                && localHeaderOffU32 != zip64Sentinel
            else {
                throw MarcoError.invalidFormat("暂不支持 ZIP64 扩展条目")
            }

            let recordSize = centralDirHeaderSize + nameLen + extraLen + commentLen
            guard recordSize <= cdEnd - cursor else {
                throw MarcoError.invalidFormat("ZIP 中央目录条目长度越界")
            }

            let nameSlice = bytes[(cursor + centralDirHeaderSize)..<(cursor + centralDirHeaderSize + nameLen)]
            cursor += recordSize

            if nameSlice.contains(0) {
                throw MarcoError.invalidFormat("ZIP 条目路径包含非法空字节")
            }

            let rawName = decodeEntryName(Data(nameSlice), utf8Flag: (generalFlags & 0x0800) != 0)
            let sanitizedName = try validateAndNormalizeEntryPath(rawName)
            guard let cleanName = sanitizedName else {
                continue
            }

            if (generalFlags & 0x0001) != 0 {
                throw MarcoError.invalidFormat("暂不支持加密 ZIP 压缩包：\(cleanName)")
            }

            guard entries.count < safeMaxEntries else {
                throw MarcoError.invalidFormat("ZIP 文件数量超过安全上限（最多 \(safeMaxEntries) 个）")
            }

            let compSize = Int(compSizeU32)
            let uncompSize = Int(uncompSizeU32)
            let localHeaderOff = Int(localHeaderOffU32)

            guard uncompSize >= 0, uncompSize <= safeMaxSingle else {
                throw MarcoError.invalidFormat("ZIP 单个文件超过安全体积上限：\(cleanName)")
            }
            guard compSize >= 0, compSize <= safeMaxTotal else {
                throw MarcoError.invalidFormat("ZIP 压缩数据体积超出安全上限：\(cleanName)")
            }
            guard totalExtractedBytes <= safeMaxTotal - uncompSize else {
                throw MarcoError.invalidFormat("ZIP 解压总体积超过安全上限")
            }

            // 3. Validate Local File Header (PK\x03\x04) and extract payload
            guard localHeaderOff >= 0,
                  localHeaderOff <= bytes.count - localFileHeaderSize,
                  bytes[localHeaderOff] == 0x50,
                  bytes[localHeaderOff + 1] == 0x4B,
                  bytes[localHeaderOff + 2] == 0x03,
                  bytes[localHeaderOff + 3] == 0x04
            else {
                throw MarcoError.invalidFormat("ZIP 本地文件头无效：\(cleanName)")
            }

            let localNameLen = Int(readU16(localHeaderOff + 26))
            let localExtraLen = Int(readU16(localHeaderOff + 28))
            let dataStart = localHeaderOff + localFileHeaderSize + localNameLen + localExtraLen
            guard dataStart >= 0,
                  dataStart <= bytes.count,
                  compSize <= bytes.count - dataStart
            else {
                throw MarcoError.invalidFormat("ZIP 条目压缩数据越界：\(cleanName)")
            }

            let compressedSlice = Data(bytes[dataStart..<(dataStart + compSize)])
            let extracted: Data
            switch method {
            case 0:
                extracted = compressedSlice
            case 8:
                if compSize == 0 && uncompSize == 0 {
                    extracted = Data()
                } else {
                    guard let inflated = ConfigDecoder.decompressDeflate(compressedSlice) else {
                        throw MarcoError.invalidFormat("ZIP Deflate 解压失败：\(cleanName)")
                    }
                    extracted = inflated
                }
            default:
                throw MarcoError.invalidFormat("不支持的 ZIP 压缩方式（method=\(method)）：\(cleanName)")
            }

            guard extracted.count <= safeMaxSingle,
                  totalExtractedBytes <= safeMaxTotal - extracted.count
            else {
                throw MarcoError.invalidFormat("ZIP 解压后体积超出安全上限：\(cleanName)")
            }
            guard extracted.count == uncompSize else {
                throw MarcoError.invalidFormat("ZIP 条目解压长度校验失败：\(cleanName)")
            }

            let computedCrc = crc32(extracted)
            guard computedCrc == expectedCrc else {
                throw MarcoError.invalidFormat("ZIP 条目 CRC32 校验失败：\(cleanName)")
            }

            totalExtractedBytes += extracted.count
            entries.append(
                MarcoZipEntry(
                    name: cleanName,
                    compressionMethod: method,
                    compressedSize: compSize,
                    uncompressedSize: extracted.count,
                    crc32: computedCrc,
                    data: extracted
                )
            )
        }

        return entries
    }

    /// Creates a deterministic, valid Stored (method 0) PKZIP archive from `[path: Data]`.
    public static func makeStoredZip(entries: [String: Data]) -> Data {
        makeZipArchive(entries: entries, compress: false)
    }

    /// Creates a deterministic, valid Deflate (method 8, falling back to Stored when empty) PKZIP archive.
    public static func makeDeflatedZip(entries: [String: Data]) -> Data {
        makeZipArchive(entries: entries, compress: true)
    }

    // MARK: - Private Helpers

    private static func makeZipArchive(entries: [String: Data], compress: Bool) -> Data {
        var archive = Data()
        var centralDirectory = Data()
        let sortedEntries = entries.sorted { $0.key < $1.key }

        for (entryName, payload) in sortedEntries {
            let nameData = Data(entryName.utf8)
            let checksum = crc32(payload)
            let method: UInt16
            let bodyData: Data
            if compress, !payload.isEmpty, let deflated = ConfigDecoder.compressDeflate(payload) {
                method = 8
                bodyData = deflated
            } else {
                method = 0
                bodyData = payload
            }

            let localHeaderOffset = UInt32(archive.count)
            let compSize = UInt32(bodyData.count)
            let uncompSize = UInt32(payload.count)
            let nameLen = UInt16(nameData.count)

            // Local File Header (30 bytes + name + data)
            appendU32(&archive, 0x0403_4B50)
            appendU16(&archive, 20)         // version needed to extract
            appendU16(&archive, 0x0800)     // UTF-8 filename flag
            appendU16(&archive, method)
            appendU16(&archive, 0)          // mod time
            appendU16(&archive, 0)          // mod date
            appendU32(&archive, checksum)
            appendU32(&archive, compSize)
            appendU32(&archive, uncompSize)
            appendU16(&archive, nameLen)
            appendU16(&archive, 0)          // extra length
            archive.append(nameData)
            archive.append(bodyData)

            // Central Directory File Header (46 bytes + name)
            appendU32(&centralDirectory, 0x0201_4B50)
            appendU16(&centralDirectory, 20)        // version made by
            appendU16(&centralDirectory, 20)        // version needed
            appendU16(&centralDirectory, 0x0800)    // UTF-8 filename flag
            appendU16(&centralDirectory, method)
            appendU16(&centralDirectory, 0)         // mod time
            appendU16(&centralDirectory, 0)         // mod date
            appendU32(&centralDirectory, checksum)
            appendU32(&centralDirectory, compSize)
            appendU32(&centralDirectory, uncompSize)
            appendU16(&centralDirectory, nameLen)
            appendU16(&centralDirectory, 0)         // extra length
            appendU16(&centralDirectory, 0)         // comment length
            appendU16(&centralDirectory, 0)         // disk number start
            appendU16(&centralDirectory, 0)         // internal attrs
            appendU32(&centralDirectory, 0)         // external attrs
            appendU32(&centralDirectory, localHeaderOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        let recordCount = UInt16(min(sortedEntries.count, Int(UInt16.max)))

        archive.append(centralDirectory)

        // End of Central Directory (22 bytes)
        appendU32(&archive, 0x0605_4B50)
        appendU16(&archive, 0)              // disk number
        appendU16(&archive, 0)              // central dir disk
        appendU16(&archive, recordCount)    // records on this disk
        appendU16(&archive, recordCount)    // total records
        appendU32(&archive, cdSize)
        appendU32(&archive, cdOffset)
        appendU16(&archive, 0)              // comment length

        return archive
    }

    private static func decodeEntryName(_ data: Data, utf8Flag: Bool) -> String {
        if utf8Flag, let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let strictUtf8 = String(data: data, encoding: .utf8), !strictUtf8.contains("\u{FFFD}") {
            return strictUtf8
        }
        return ConfigDecoder.decodeText(data)
    }

    /// Validates an archive entry path against traversal attacks and returns a normalized
    /// relative path, or `nil` when the entry is a directory or macOS/Windows junk metadata.
    private static func validateAndNormalizeEntryPath(_ rawName: String) throws -> String? {
        if rawName.contains("\0") {
            throw MarcoError.invalidFormat("ZIP 条目路径包含非法空字节")
        }
        let unified = rawName.replacingOccurrences(of: "\\", with: "/")
        if unified.hasPrefix("/") {
            throw MarcoError.invalidFormat("ZIP 禁止包含绝对路径条目：\(rawName)")
        }
        let scalars = Array(unified.unicodeScalars)
        if scalars.count >= 2 && scalars[1] == ":" {
            let first = scalars[0].value
            if (first >= 0x41 && first <= 0x5A) || (first >= 0x61 && first <= 0x7A) {
                throw MarcoError.invalidFormat("ZIP 禁止包含盘符路径条目：\(rawName)")
            }
        }

        let rawSegments = unified.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        for seg in rawSegments where seg == ".." {
            throw MarcoError.invalidFormat("ZIP 检测到目录穿越路径：\(rawName)")
        }

        if unified.isEmpty || unified.hasSuffix("/") {
            return nil
        }

        let normalizedSegments = rawSegments.filter { !$0.isEmpty && $0 != "." }
        guard !normalizedSegments.isEmpty else { return nil }

        if normalizedSegments.contains(where: { $0 == "__MACOSX" }) {
            return nil
        }
        if let fileName = normalizedSegments.last {
            if fileName == ".DS_Store" || fileName == "Thumbs.db" || fileName.hasPrefix("._") {
                return nil
            }
        }

        return normalizedSegments.joined(separator: "/")
    }

    private static func appendU16(_ out: inout Data, _ value: UInt16) {
        out.append(UInt8(value & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendU32(_ out: inout Data, _ value: UInt32) {
        out.append(UInt8(value & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8((value >> 16) & 0xFF))
        out.append(UInt8((value >> 24) & 0xFF))
    }
}
