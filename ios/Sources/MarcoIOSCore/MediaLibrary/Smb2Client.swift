// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation
import Network
import Security

public struct Smb2Entry: Equatable, Hashable, Sendable {
    public let name: String
    public let relativePath: String
    public let isDir: Bool
    public let size: Int64

    public init(name: String, relativePath: String, isDir: Bool, size: Int64) {
        self.name = name
        self.relativePath = relativePath
        self.isDir = isDir
        self.size = size
    }
}

public struct Smb2FileHandle: Equatable, Sendable {
    public let fileId: Data
    public let size: Int64

    public init(fileId: Data, size: Int64) {
        self.fileId = fileId
        self.size = size
    }
}

public struct SmbParsedAddress: Equatable, Hashable, Sendable {
    public let host: String
    public let port: UInt16
    public let share: String
    public let subPath: String
    public let username: String
    public let domain: String

    public init(
        host: String,
        port: UInt16 = 445,
        share: String = "",
        subPath: String = "",
        username: String = "",
        domain: String = ""
    ) {
        self.host = host
        self.port = port
        self.share = share
        self.subPath = subPath
        self.username = username
        self.domain = domain
    }
}

public struct Smb2Error: LocalizedError, Sendable {
    public let status: UInt32
    public let message: String

    public init(_ message: String, status: UInt32 = 0) {
        self.status = status
        self.message = message
    }

    public var errorDescription: String? { message }
}

/// Pure-Swift SMB2/SMB2.1 client over TCP (default port 445) using Apple `Network.framework`,
/// with RFC 1320 MD4 + MS-NLMP NTLMv2 and Guest/Anonymous authentication, directory enumeration,
/// and random-access byte-range file reads.
public actor Smb2Client {
    private static let cmdNegotiate: UInt16 = 0x0000
    private static let cmdSessionSetup: UInt16 = 0x0001
    private static let cmdTreeConnect: UInt16 = 0x0003
    private static let cmdCreate: UInt16 = 0x0005
    private static let cmdClose: UInt16 = 0x0006
    private static let cmdRead: UInt16 = 0x0008
    private static let cmdQueryDirectory: UInt16 = 0x000E

    private static let statusSuccess: UInt32 = 0x0000_0000
    private static let statusMoreProcessing: UInt32 = 0xC000_0016
    private static let statusNoMoreFiles: UInt32 = 0x8000_0006
    private static let statusEndOfFile: UInt32 = 0xC000_0011
    private static let statusAccessDenied: UInt32 = 0xC000_0022
    private static let statusLogonFailure: UInt32 = 0xC000_006D
    private static let statusBadNetworkName: UInt32 = 0xC000_00CC
    private static let statusObjectNameNotFound: UInt32 = 0xC000_0034

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "com.pilipala.marcoMovie.ios.smb2")
    private var readBuffer = Data()
    private var messageId: UInt64 = 0
    private var sessionId: UInt64 = 0
    private var treeId: UInt32 = 0
    private var negotiatedDialect: UInt16 = 0x0202
    private var maxReadSize: Int = 65_536
    private var closed = false

    private init(connection: NWConnection) {
        self.connection = connection
    }

    /// Parses `smb://host[:port]/share/subpath`, `\\host\share\subpath`, `host:port/share/subpath`,
    /// and `DOMAIN\user` / `DOMAIN;user@host` into normalized SMB connection fields.
    public static func parseAddress(
        _ rawAddress: String,
        shareName: String = "",
        subPath: String = "",
        port: Int? = nil,
        username: String = "",
        domain: String = ""
    ) -> SmbParsedAddress {
        var cleaned = rawAddress
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "：", with: ":")
            .replacingOccurrences(of: "／", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var resolvedHost = ""
        var resolvedPort: Int = (port ?? 0) > 0 ? (port ?? 445) : 445
        var resolvedShare = shareName
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        var resolvedSubPath = subPath
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        var resolvedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedDomain = domain.trimmingCharacters(in: .whitespacesAndNewlines)

        // Normalize Windows UNC `\\host\share\subpath` or `//host/share/subpath` to smb://
        if cleaned.hasPrefix("\\\\") {
            let body = String(cleaned.dropFirst(2)).replacingOccurrences(of: "\\", with: "/")
            cleaned = "smb://\(body)"
        } else if cleaned.hasPrefix("//") {
            cleaned = "smb:\(cleaned)"
        } else {
            cleaned = cleaned.replacingOccurrences(of: "\\", with: "/")
        }

        let probeString: String
        if cleaned.lowercased().hasPrefix("smb://") || cleaned.lowercased().hasPrefix("cifs://") {
            probeString = cleaned
        } else if !cleaned.isEmpty {
            probeString = "smb://\(cleaned)"
        } else {
            probeString = ""
        }

        if let comps = URLComponents(string: probeString), let h = comps.host, !h.isEmpty {
            resolvedHost = h
            if let p = comps.port, p > 0, (port == nil || port == 445) {
                resolvedPort = p
            }
            if let urlUser = comps.user, !urlUser.isEmpty, resolvedUser.isEmpty {
                if let semi = urlUser.firstIndex(of: ";") {
                    let domPart = String(urlUser[..<semi])
                    let usrPart = String(urlUser[urlUser.index(after: semi)...])
                    if resolvedDomain.isEmpty { resolvedDomain = domPart }
                    resolvedUser = usrPart
                } else {
                    resolvedUser = urlUser
                }
            }
            let segments = comps.path
                .split(separator: "/")
                .map { String($0).removingPercentEncoding ?? String($0) }
                .filter { !$0.isEmpty }
            if !segments.isEmpty {
                if resolvedShare.isEmpty {
                    resolvedShare = segments[0]
                    if resolvedSubPath.isEmpty && segments.count > 1 {
                        resolvedSubPath = segments.dropFirst().joined(separator: "/")
                    }
                } else if resolvedSubPath.isEmpty {
                    if segments[0].caseInsensitiveCompare(resolvedShare) == .orderedSame {
                        if segments.count > 1 {
                            resolvedSubPath = segments.dropFirst().joined(separator: "/")
                        }
                    } else {
                        resolvedSubPath = segments.joined(separator: "/")
                    }
                }
            }
        } else if !cleaned.isEmpty {
            let stripped = cleaned
                .replacingOccurrences(of: "smb://", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: "cifs://", with: "", options: .caseInsensitive)
            let parts = stripped.split(separator: "/").map(String.init)
            if let hostPort = parts.first {
                if let colon = hostPort.lastIndex(of: ":"),
                   !hostPort.contains("]"),
                   let parsedPort = Int(hostPort[hostPort.index(after: colon)...]),
                   (1...65535).contains(parsedPort)
                {
                    resolvedHost = String(hostPort[..<colon])
                    if port == nil || port == 445 {
                        resolvedPort = parsedPort
                    }
                } else {
                    resolvedHost = hostPort
                }
            }
            if parts.count > 1 && resolvedShare.isEmpty {
                resolvedShare = parts[1]
            }
            if parts.count > 2 && resolvedSubPath.isEmpty {
                resolvedSubPath = parts.dropFirst(2).joined(separator: "/")
            }
        }

        // Split `DOMAIN\username` when passed in the username field.
        if let slash = resolvedUser.firstIndex(of: "\\") {
            let domPart = String(resolvedUser[..<slash]).trimmingCharacters(in: .whitespacesAndNewlines)
            let usrPart = String(resolvedUser[resolvedUser.index(after: slash)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !usrPart.isEmpty {
                if resolvedDomain.isEmpty && !domPart.isEmpty {
                    resolvedDomain = domPart
                }
                resolvedUser = usrPart
            }
        }

        return SmbParsedAddress(
            host: resolvedHost.trimmingCharacters(in: .whitespacesAndNewlines),
            port: UInt16(clamping: max(1, min(65535, resolvedPort))),
            share: resolvedShare,
            subPath: resolvedSubPath,
            username: resolvedUser,
            domain: resolvedDomain
        )
    }

    public static func connect(
        host: String,
        port: UInt16 = 445,
        share: String,
        username: String = "",
        password: String = "",
        domain: String = ""
    ) async throws -> Smb2Client {
        let parsed = parseAddress(
            host,
            shareName: share,
            port: Int(port),
            username: username,
            domain: domain
        )
        let cleanHost = parsed.host
        let cleanShare = parsed.share
        guard !cleanHost.isEmpty else { throw Smb2Error("请输入有效的 SMB 服务器地址") }
        guard !cleanShare.isEmpty else { throw Smb2Error("请填写 SMB 共享目录名称（例如 Movies）") }
        guard let nwPort = NWEndpoint.Port(rawValue: parsed.port) else {
            throw Smb2Error("SMB 端口号无效")
        }

        let conn = NWConnection(host: NWEndpoint.Host(cleanHost), port: nwPort, using: .tcp)
        let client = Smb2Client(connection: conn)
        do {
            try await client.startConnection()
            try await client.negotiate()
            try await client.authenticate(
                username: parsed.username,
                password: password,
                domain: parsed.domain
            )
            try await client.treeConnect(host: cleanHost, share: cleanShare)
            return client
        } catch {
            await client.close()
            throw error
        }
    }

    public func close() {
        guard !closed else { return }
        closed = true
        connection.cancel()
        readBuffer.removeAll(keepingCapacity: false)
    }

    public func listDirectory(_ relativePath: String) async throws -> [Smb2Entry] {
        let normalized = Self.normalizeSmbPath(relativePath)
        let handle = try await create(smbPath: normalized, isDirectory: true)
        var results: [Smb2Entry] = []
        do {
            var restart = true
            while true {
                var body = Data(count: 34)
                Self.writeU16LE(&body, at: 0, 33) // StructureSize
                body[2] = 0x03 // FileBothDirectoryInformation
                body[3] = restart ? 0x01 : 0x00
                Self.writeU32LE(&body, at: 4, 0)
                body.replaceSubrange(8..<24, with: handle.fileId.prefix(16))
                Self.writeU16LE(&body, at: 24, 96) // 64 + 32
                Self.writeU16LE(&body, at: 26, 2)  // "*" UTF-16LE
                Self.writeU32LE(&body, at: 28, 65_536)
                body[32] = 0x2A
                body[33] = 0x00

                let resp = try await exchange(command: Self.cmdQueryDirectory, body: body)
                restart = false
                if resp.status == Self.statusNoMoreFiles { break }
                if resp.status != Self.statusSuccess {
                    throw Smb2Error(Self.describeStatus(resp.status, fallback: "读取 SMB 目录失败"), status: resp.status)
                }
                guard resp.payload.count >= 8 else { break }
                let outOff = Int(Self.readU16LE(resp.payload, at: 2))
                let outLen = Int(Self.readU32LE(resp.payload, at: 4))
                let start = outOff - 64
                guard start >= 0, outLen > 0, start + outLen <= resp.payload.count else { break }
                let buf = resp.payload.subdata(in: start..<(start + outLen))
                var pos = 0
                while pos + 94 <= buf.count {
                    let nextOff = Int(Self.readU32LE(buf, at: pos))
                    let endOfFile = Self.readI64LE(buf, at: pos + 40)
                    let attrs = Self.readU32LE(buf, at: pos + 56)
                    let nameLen = Int(Self.readU32LE(buf, at: pos + 60))
                    let nameStart = pos + 94
                    if nameLen > 0 && nameStart + nameLen <= buf.count {
                        let name = Self.decodeUtf16LE(buf.subdata(in: nameStart..<(nameStart + nameLen)))
                        if name != "." && name != ".." && !name.isEmpty {
                            let isDir = (attrs & 0x0000_0010) != 0
                            let childPath = normalized.isEmpty ? name : "\(normalized)/\(name)"
                            results.append(
                                Smb2Entry(
                                    name: name,
                                    relativePath: childPath.replacingOccurrences(of: "\\", with: "/"),
                                    isDir: isDir,
                                    size: max(0, endOfFile)
                                )
                            )
                        }
                    }
                    if nextOff == 0 { break }
                    pos += nextOff
                }
            }
            await closeHandle(handle.fileId)
        } catch {
            await closeHandle(handle.fileId)
            throw error
        }

        results.sort { a, b in
            if a.isDir != b.isDir { return a.isDir }
            return a.name.lowercased() < b.name.lowercased()
        }
        return results
    }

    public func openFile(_ relativePath: String) async throws -> Smb2FileHandle {
        try await create(smbPath: Self.normalizeSmbPath(relativePath), isDirectory: false)
    }

    public func readFileChunk(handle: Smb2FileHandle, offset: UInt64, length: Int) async throws -> Data {
        let dialectCap = negotiatedDialect >= 0x0210 ? 262_144 : 65_536
        let safeLen = min(length, min(maxReadSize, dialectCap))
        guard safeLen > 0 else { return Data() }
        let creditCharge: UInt16 = negotiatedDialect >= 0x0210
            ? max(1, UInt16((safeLen + 65_535) / 65_536))
            : 1
        var body = Data(count: 49)
        Self.writeU16LE(&body, at: 0, 49)
        Self.writeU32LE(&body, at: 4, UInt32(safeLen))
        Self.writeU64LE(&body, at: 8, offset)
        body.replaceSubrange(16..<32, with: handle.fileId.prefix(16))

        let resp = try await exchange(command: Self.cmdRead, body: body, creditCharge: creditCharge)
        if resp.status == Self.statusEndOfFile { return Data() }
        guard resp.status == Self.statusSuccess else {
            throw Smb2Error(Self.describeStatus(resp.status, fallback: "读取 SMB 文件内容失败"), status: resp.status)
        }
        guard resp.payload.count >= 16 else { return Data() }
        let dataOff = Int(resp.payload[2])
        let dataLen = Int(Self.readU32LE(resp.payload, at: 4))
        let start = dataOff - 64
        guard start >= 0, dataLen > 0, start + dataLen <= resp.payload.count else { return Data() }
        return resp.payload.subdata(in: start..<(start + dataLen))
    }

    public func closeFile(_ handle: Smb2FileHandle) async {
        await closeHandle(handle.fileId)
    }

    // MARK: - SMB2 Wire Operations

    private func startConnection() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = MarcoOnceFlag()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard once.tryClaim() else { return }
                    cont.resume(returning: ())
                case .failed(let err):
                    guard once.tryClaim() else { return }
                    cont.resume(throwing: Smb2Error("SMB 连接失败：\(err)"))
                case .cancelled:
                    guard once.tryClaim() else { return }
                    cont.resume(throwing: Smb2Error("SMB 连接已取消"))
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    private func negotiate() async throws {
        let dialects: [UInt16] = [0x0202, 0x0210]
        var body = Data(count: 36 + dialects.count * 2)
        Self.writeU16LE(&body, at: 0, 36)
        Self.writeU16LE(&body, at: 2, UInt16(dialects.count))
        Self.writeU16LE(&body, at: 4, 1)
        for i in 0..<16 { body[12 + i] = UInt8.random(in: 0...255) }
        for (idx, d) in dialects.enumerated() {
            Self.writeU16LE(&body, at: 36 + idx * 2, d)
        }
        let resp = try await exchange(command: Self.cmdNegotiate, body: body)
        guard resp.status == Self.statusSuccess else {
            throw Smb2Error(Self.describeStatus(resp.status, fallback: "SMB2 协议协商失败"), status: resp.status)
        }
        if resp.payload.count >= 6 {
            negotiatedDialect = Self.readU16LE(resp.payload, at: 4)
        }
        if resp.payload.count >= 36 {
            let serverMaxRead = Int(Self.readU32LE(resp.payload, at: 32))
            if serverMaxRead >= 4096 {
                maxReadSize = min(serverMaxRead, 256 * 1024)
            }
        }
    }

    private func authenticate(username: String, password: String, domain: String) async throws {
        let type1 = Self.buildNtlmType1()
        let resp1 = try await sendSessionSetup(secBuf: type1)
        if resp1.status == Self.statusSuccess {
            sessionId = resp1.sessionId
            return
        }
        guard resp1.status == Self.statusMoreProcessing else {
            throw Smb2Error(Self.describeStatus(resp1.status, fallback: "SMB 会话认证初始化失败"), status: resp1.status)
        }
        sessionId = resp1.sessionId
        let secBuf = Self.extractSecurityBuffer(resp1.payload)
        let parsed = try Self.parseNtlmType2(secBuf)
        let type3 = Self.buildNtlmType3(
            username: username,
            password: password,
            domain: domain,
            serverChallenge: parsed.serverChallenge,
            targetInfo: parsed.targetInfo
        )
        let resp2 = try await sendSessionSetup(secBuf: type3)
        guard resp2.status == Self.statusSuccess else {
            throw Smb2Error(Self.describeStatus(resp2.status, fallback: "SMB 认证失败，请检查账号或密码"), status: resp2.status)
        }
        sessionId = resp2.sessionId
    }

    private func sendSessionSetup(secBuf: Data) async throws -> (status: UInt32, treeId: UInt32, sessionId: UInt64, payload: Data) {
        var body = Data(count: 24 + secBuf.count)
        Self.writeU16LE(&body, at: 0, 25)
        body[3] = 1
        Self.writeU16LE(&body, at: 12, 88) // 64 + 24
        Self.writeU16LE(&body, at: 14, UInt16(secBuf.count))
        body.replaceSubrange(24..<(24 + secBuf.count), with: secBuf)
        return try await exchange(command: Self.cmdSessionSetup, body: body)
    }

    private func treeConnect(host: String, share: String) async throws {
        let unc = Self.encodeUtf16LE("\\\\\(host)\\\(share)")
        var body = Data(count: 8 + unc.count)
        Self.writeU16LE(&body, at: 0, 9)
        Self.writeU16LE(&body, at: 4, 72) // 64 + 8
        Self.writeU16LE(&body, at: 6, UInt16(unc.count))
        body.replaceSubrange(8..<(8 + unc.count), with: unc)
        let resp = try await exchange(command: Self.cmdTreeConnect, body: body)
        guard resp.status == Self.statusSuccess else {
            throw Smb2Error(Self.describeStatus(resp.status, fallback: "连接 SMB 共享目录「\(share)」失败"), status: resp.status)
        }
        treeId = resp.treeId
    }

    private func create(smbPath: String, isDirectory: Bool) async throws -> Smb2FileHandle {
        let nameBytes = Self.encodeUtf16LE(smbPath)
        var body = Data(count: 56 + max(1, nameBytes.count))
        Self.writeU16LE(&body, at: 0, 57)
        Self.writeU32LE(&body, at: 4, 2)
        Self.writeU32LE(&body, at: 24, isDirectory ? 0x0010_0081 : 0x0012_0089)
        Self.writeU32LE(&body, at: 28, isDirectory ? 0x0000_0010 : 0x0000_0080)
        Self.writeU32LE(&body, at: 32, 0x0000_0007)
        Self.writeU32LE(&body, at: 36, 1)
        Self.writeU32LE(&body, at: 40, isDirectory ? 0x0000_0001 : 0x0000_0040)
        Self.writeU16LE(&body, at: 44, 120) // 64 + 56
        Self.writeU16LE(&body, at: 46, UInt16(nameBytes.count))
        if !nameBytes.isEmpty {
            body.replaceSubrange(56..<(56 + nameBytes.count), with: nameBytes)
        }
        let resp = try await exchange(command: Self.cmdCreate, body: body)
        guard resp.status == Self.statusSuccess else {
            throw Smb2Error(
                Self.describeStatus(resp.status, fallback: isDirectory ? "无法打开 SMB 目录" : "无法打开 SMB 文件"),
                status: resp.status
            )
        }
        guard resp.payload.count >= 80 else { throw Smb2Error("SMB CREATE 响应格式无效") }
        let eof = Self.readI64LE(resp.payload, at: 48)
        let fid = resp.payload.subdata(in: 64..<80)
        return Smb2FileHandle(fileId: fid, size: max(0, eof))
    }

    private func closeHandle(_ fileId: Data) async {
        guard !closed else { return }
        var body = Data(count: 24)
        Self.writeU16LE(&body, at: 0, 24)
        body.replaceSubrange(8..<24, with: fileId.prefix(16))
        _ = try? await exchange(command: Self.cmdClose, body: body)
    }

    private func exchange(
        command: UInt16,
        body: Data,
        creditCharge: UInt16 = 1
    ) async throws -> (status: UInt32, treeId: UInt32, sessionId: UInt64, payload: Data) {
        let effectiveCharge: UInt16 = negotiatedDialect >= 0x0210 ? max(1, creditCharge) : 1
        let msgId = messageId
        messageId &+= UInt64(effectiveCharge)
        let packetLen = 64 + body.count
        var frame = Data(count: 4 + packetLen)
        frame[0] = 0x00
        frame[1] = UInt8((packetLen >> 16) & 0xFF)
        frame[2] = UInt8((packetLen >> 8) & 0xFF)
        frame[3] = UInt8(packetLen & 0xFF)

        frame[4] = 0xFE; frame[5] = 0x53; frame[6] = 0x4D; frame[7] = 0x42
        Self.writeU16LE(&frame, at: 4 + 4, 64)
        Self.writeU16LE(&frame, at: 4 + 6, effectiveCharge)
        Self.writeU16LE(&frame, at: 4 + 12, command)
        Self.writeU16LE(&frame, at: 4 + 14, 64)
        Self.writeU64LE(&frame, at: 4 + 24, msgId)
        Self.writeU32LE(&frame, at: 4 + 36, treeId)
        Self.writeU64LE(&frame, at: 4 + 40, sessionId)
        frame.replaceSubrange(68..<(68 + body.count), with: body)

        try await sendAll(frame)
        let respBytes = try await readFrame()
        guard respBytes.count >= 64,
              respBytes[0] == 0xFE, respBytes[1] == 0x53, respBytes[2] == 0x4D, respBytes[3] == 0x42
        else {
            throw Smb2Error("服务器返回的不是有效的 SMB2 协议响应")
        }
        let status = Self.readU32LE(respBytes, at: 8)
        let rTreeId = Self.readU32LE(respBytes, at: 36)
        let rSessionId = Self.readU64LE(respBytes, at: 40)
        return (status, rTreeId, rSessionId, respBytes.subdata(in: 64..<respBytes.count))
    }

    private func sendAll(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { err in
                if let err = err { cont.resume(throwing: Smb2Error("SMB 发送失败：\(err)")) }
                else { cont.resume(returning: ()) }
            })
        }
    }

    private func readExact(_ count: Int) async throws -> Data {
        while readBuffer.count < count {
            let chunk: Data = try await withCheckedThrowingContinuation { cont in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { data, _, isComplete, err in
                    if let err = err {
                        cont.resume(throwing: Smb2Error("SMB 接收失败：\(err)"))
                        return
                    }
                    if let data = data, !data.isEmpty {
                        cont.resume(returning: data)
                        return
                    }
                    if isComplete {
                        cont.resume(throwing: Smb2Error("SMB 连接已断开"))
                    } else {
                        cont.resume(returning: Data())
                    }
                }
            }
            if chunk.isEmpty { throw Smb2Error("SMB 连接意外中断") }
            readBuffer.append(chunk)
        }
        let out = readBuffer.subdata(in: 0..<count)
        readBuffer.removeSubrange(0..<count)
        return out
    }

    private func readFrame() async throws -> Data {
        let lenHdr = try await readExact(4)
        let frameLen = (Int(lenHdr[1]) << 16) | (Int(lenHdr[2]) << 8) | Int(lenHdr[3])
        guard frameLen >= 64, frameLen <= 16 * 1024 * 1024 else {
            throw Smb2Error("SMB 帧长度无效 (\(frameLen))")
        }
        return try await readExact(frameLen)
    }

    // MARK: - NTLMv2 + RFC 1320 MD4

    public static func buildNtlmType1() -> Data {
        var buf = Data(count: 32)
        buf.replaceSubrange(0..<8, with: Data("NTLMSSP\0".utf8))
        writeU32LE(&buf, at: 8, 1)
        writeU32LE(&buf, at: 12, 0x6008_8215)
        return buf
    }

    public static func extractSecurityBuffer(_ payload: Data) -> Data {
        guard payload.count >= 8 else { return Data() }
        let secOff = Int(readU16LE(payload, at: 4))
        let secLen = Int(readU16LE(payload, at: 6))
        let start = secOff - 64
        guard start >= 0, start + secLen <= payload.count else { return Data() }
        return payload.subdata(in: start..<(start + secLen))
    }

    public static func parseNtlmType2(_ secBuf: Data) throws -> (serverChallenge: Data, targetInfo: Data) {
        let sig = Data("NTLMSSP\0".utf8)
        guard let range = secBuf.range(of: sig),
              secBuf.count - range.lowerBound >= 32
        else {
            throw Smb2Error("SMB 服务器未返回有效的 NTLM 质询包")
        }
        let ntlm = secBuf.subdata(in: range.lowerBound..<secBuf.count)
        guard readU32LE(ntlm, at: 8) == 2 else { throw Smb2Error("SMB NTLM 质询类型异常") }
        let challenge = ntlm.subdata(in: 24..<32)
        var targetInfo = Data()
        if ntlm.count >= 48 {
            let tiLen = Int(readU16LE(ntlm, at: 40))
            let tiOff = Int(readU32LE(ntlm, at: 44))
            if tiLen > 0 && tiOff + tiLen <= ntlm.count {
                targetInfo = ntlm.subdata(in: tiOff..<(tiOff + tiLen))
            }
        }
        return (challenge, targetInfo)
    }

    public static func buildNtlmType3(
        username: String,
        password: String,
        domain: String,
        serverChallenge: Data,
        targetInfo: Data
    ) -> Data {
        let domainBytes = encodeUtf16LE(domain)
        let userBytes = encodeUtf16LE(username)
        let hostBytes = encodeUtf16LE("MARCO")

        let lmResp: Data
        let ntResp: Data
        if username.isEmpty {
            lmResp = Data()
            ntResp = Data()
        } else {
            let ntHash = md4(encodeUtf16LE(password))
            let userDom = encodeUtf16LE("\(username.uppercased())\(domain)")
            let ntlmv2Hash = hmacMd5(key: ntHash, data: userDom)
            var clientChallenge = Data(count: 8)
            for i in 0..<8 { clientChallenge[i] = UInt8.random(in: 0...255) }
            let unixMs = UInt64(Date().timeIntervalSince1970 * 1000)
            let fileTime = (unixMs &+ 11_644_473_600_000) &* 10_000

            var blob = Data(count: 28 + targetInfo.count + 4)
            blob[0] = 0x01; blob[1] = 0x01
            writeU64LE(&blob, at: 8, fileTime)
            blob.replaceSubrange(16..<24, with: clientChallenge)
            if !targetInfo.isEmpty {
                blob.replaceSubrange(28..<(28 + targetInfo.count), with: targetInfo)
            }
            var ntInput = Data(serverChallenge)
            ntInput.append(blob)
            let ntProof = hmacMd5(key: ntlmv2Hash, data: ntInput)
            var ntBuf = Data(ntProof)
            ntBuf.append(blob)
            ntResp = ntBuf

            var lmInput = Data(serverChallenge)
            lmInput.append(clientChallenge)
            let lmProof = hmacMd5(key: ntlmv2Hash, data: lmInput)
            var lmBuf = Data(lmProof)
            lmBuf.append(clientChallenge)
            lmResp = lmBuf
        }

        let headerLen = 72
        var offset = headerLen
        let domOff = offset; offset += domainBytes.count
        let userOff = offset; offset += userBytes.count
        let hostOff = offset; offset += hostBytes.count
        let lmOff = offset; offset += lmResp.count
        let ntOff = offset; offset += ntResp.count

        var out = Data(count: offset)
        out.replaceSubrange(0..<8, with: Data("NTLMSSP\0".utf8))
        writeU32LE(&out, at: 8, 3)
        writeSecBuf(&out, pos: 12, len: lmResp.count, offset: lmOff)
        writeSecBuf(&out, pos: 20, len: ntResp.count, offset: ntOff)
        writeSecBuf(&out, pos: 28, len: domainBytes.count, offset: domOff)
        writeSecBuf(&out, pos: 36, len: userBytes.count, offset: userOff)
        writeSecBuf(&out, pos: 44, len: hostBytes.count, offset: hostOff)
        writeSecBuf(&out, pos: 52, len: 0, offset: offset)
        writeU32LE(&out, at: 60, 0x6008_8215)

        out.replaceSubrange(domOff..<(domOff + domainBytes.count), with: domainBytes)
        out.replaceSubrange(userOff..<(userOff + userBytes.count), with: userBytes)
        out.replaceSubrange(hostOff..<(hostOff + hostBytes.count), with: hostBytes)
        out.replaceSubrange(lmOff..<(lmOff + lmResp.count), with: lmResp)
        out.replaceSubrange(ntOff..<(ntOff + ntResp.count), with: ntResp)
        return out
    }

    private static func writeSecBuf(_ data: inout Data, pos: Int, len: Int, offset: Int) {
        writeU16LE(&data, at: pos, UInt16(len))
        writeU16LE(&data, at: pos + 2, UInt16(len))
        writeU32LE(&data, at: pos + 4, UInt32(offset))
    }

    public static func hmacMd5(key: Data, data: Data) -> Data {
        let code = HMAC<Insecure.MD5>.authenticationCode(for: data, using: SymmetricKey(data: key))
        return Data(code)
    }

    /// RFC 1320 MD4 implementation used to compute NTLM NT hashes (`MD4(UTF16LE(password))`).
    public static func md4(_ input: Data) -> Data {
        let bitLen = UInt64(input.count) &* 8
        let padLen = ((56 - (input.count + 1) % 64) + 64) % 64
        var msg = Data(count: input.count + 1 + padLen + 8)
        msg.replaceSubrange(0..<input.count, with: input)
        msg[input.count] = 0x80
        writeU64LE(&msg, at: msg.count - 8, bitLen)

        var a: UInt32 = 0x6745_2301
        var b: UInt32 = 0xEFCD_AB89
        var c: UInt32 = 0x98BA_DCFE
        var d: UInt32 = 0x1032_5476

        func rotl(_ x: UInt32, _ s: UInt32) -> UInt32 { (x << s) | (x >> (32 - s)) }
        func f(_ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 { (x & y) | (~x & z) }
        func g(_ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 { (x & y) | (x & z) | (y & z) }
        func h(_ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 { x ^ y ^ z }

        var x = [UInt32](repeating: 0, count: 16)
        for i in stride(from: 0, to: msg.count, by: 64) {
            for j in 0..<16 { x[j] = readU32LE(msg, at: i + j * 4) }
            let aa = a, bb = b, cc = c, dd = d

            for k in stride(from: 0, to: 16, by: 4) {
                a = rotl(a &+ f(b, c, d) &+ x[k], 3)
                d = rotl(d &+ f(a, b, c) &+ x[k + 1], 7)
                c = rotl(c &+ f(d, a, b) &+ x[k + 2], 11)
                b = rotl(b &+ f(c, d, a) &+ x[k + 3], 19)
            }
            for k in 0..<4 {
                a = rotl(a &+ g(b, c, d) &+ x[k] &+ 0x5A82_7999, 3)
                d = rotl(d &+ g(a, b, c) &+ x[k + 4] &+ 0x5A82_7999, 5)
                c = rotl(c &+ g(d, a, b) &+ x[k + 8] &+ 0x5A82_7999, 9)
                b = rotl(b &+ g(c, d, a) &+ x[k + 12] &+ 0x5A82_7999, 13)
            }
            let idx3 = [0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15]
            for k in stride(from: 0, to: 16, by: 4) {
                a = rotl(a &+ h(b, c, d) &+ x[idx3[k]] &+ 0x6ED9_EBA1, 3)
                d = rotl(d &+ h(a, b, c) &+ x[idx3[k + 1]] &+ 0x6ED9_EBA1, 9)
                c = rotl(c &+ h(d, a, b) &+ x[idx3[k + 2]] &+ 0x6ED9_EBA1, 11)
                b = rotl(b &+ h(c, d, a) &+ x[idx3[k + 3]] &+ 0x6ED9_EBA1, 15)
            }

            a = a &+ aa; b = b &+ bb; c = c &+ cc; d = d &+ dd
        }

        var out = Data(count: 16)
        writeU32LE(&out, at: 0, a)
        writeU32LE(&out, at: 4, b)
        writeU32LE(&out, at: 8, c)
        writeU32LE(&out, at: 12, d)
        return out
    }

    // MARK: - Byte & String Utilities

    private static func normalizeSmbPath(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "\\")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\\"))
    }

    private static func encodeUtf16LE(_ value: String) -> Data {
        let units = Array(value.utf16)
        var out = Data(count: units.count * 2)
        for (i, u) in units.enumerated() {
            out[i * 2] = UInt8(u & 0xFF)
            out[i * 2 + 1] = UInt8((u >> 8) & 0xFF)
        }
        return out
    }

    private static func decodeUtf16LE(_ data: Data) -> String {
        let count = data.count / 2
        var units = [UInt16](repeating: 0, count: count)
        for i in 0..<count {
            units[i] = UInt16(data[i * 2]) | (UInt16(data[i * 2 + 1]) << 8)
        }
        return String(utf16CodeUnits: units, count: count)
    }

    private static func describeStatus(_ status: UInt32, fallback: String) -> String {
        switch status {
        case statusLogonFailure: return "SMB 用户名或密码错误 (0xC000006D)"
        case statusAccessDenied: return "SMB 权限不足 (0xC0000022)"
        case statusBadNetworkName: return "SMB 共享目录不存在 (0xC00000CC)"
        case statusObjectNameNotFound: return "SMB 文件或目录不存在 (0xC0000034)"
        default: return "\(fallback) (0x\(String(status, radix: 16).uppercased()))"
        }
    }

    private static func readU16LE(_ d: Data, at o: Int) -> UInt16 {
        UInt16(d[o]) | (UInt16(d[o + 1]) << 8)
    }

    private static func readU32LE(_ d: Data, at o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }

    private static func readU64LE(_ d: Data, at o: Int) -> UInt64 {
        UInt64(readU32LE(d, at: o)) | (UInt64(readU32LE(d, at: o + 4)) << 32)
    }

    private static func readI64LE(_ d: Data, at o: Int) -> Int64 {
        Int64(bitPattern: readU64LE(d, at: o))
    }

    private static func writeU16LE(_ d: inout Data, at o: Int, _ v: UInt16) {
        d[o] = UInt8(v & 0xFF)
        d[o + 1] = UInt8((v >> 8) & 0xFF)
    }

    private static func writeU32LE(_ d: inout Data, at o: Int, _ v: UInt32) {
        d[o] = UInt8(v & 0xFF)
        d[o + 1] = UInt8((v >> 8) & 0xFF)
        d[o + 2] = UInt8((v >> 16) & 0xFF)
        d[o + 3] = UInt8((v >> 24) & 0xFF)
    }

    private static func writeU64LE(_ d: inout Data, at o: Int, _ v: UInt64) {
        writeU32LE(&d, at: o, UInt32(v & 0xFFFF_FFFF))
        writeU32LE(&d, at: o + 4, UInt32((v >> 32) & 0xFFFF_FFFF))
    }
}

// MARK: - Loopback HTTP 206 Range Proxy for SMB2 Media Playback

/// Loopback-only (`127.0.0.1:0`) `NWListener` streaming proxy that exposes SMB2 share files
/// to `AVPlayer`, `libmpv`, and `HttpRangeIsoReader` with `Accept-Ranges: bytes` + `206 Partial Content`
/// by streaming 64 KiB chunks from `Smb2Client.readFileChunk` directly over `NWConnection` with backpressure.
public final class SmbMediaStreamProxy: @unchecked Sendable {
    public static let shared = SmbMediaStreamProxy()

    public struct Target: Sendable {
        public let host: String
        public let port: UInt16
        public let share: String
        public let username: String
        public let password: String
        public let domain: String
        public let relativePath: String
        public let fileSize: Int64

        public init(
            host: String,
            port: UInt16,
            share: String,
            username: String,
            password: String,
            domain: String,
            relativePath: String,
            fileSize: Int64
        ) {
            self.host = host
            self.port = port
            self.share = share
            self.username = username
            self.password = password
            self.domain = domain
            self.relativePath = relativePath
            self.fileSize = fileSize
        }
    }

    private let queue = DispatchQueue(label: "com.pilipala.marcoMovie.ios.smb-stream-proxy")
    private let lock = NSLock()
    private var listener: NWListener?
    private var port: UInt16 = 0
    private var targetsByToken: [String: Target] = [:]
    private var tokenOrder: [String] = []
    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private let maxRetainedSessions = 16

    public init() {}

    deinit {
        stop()
    }

    public var listeningPort: UInt16 {
        lock.lock()
        defer { lock.unlock() }
        return port
    }

    /// Probes the SMB2 file size via `Smb2Client`, ensures the loopback `NWListener` is running,
    /// and returns a random-token seekable HTTP URL preserving the original file extension.
    public func registerFile(
        host: String,
        port smbPort: UInt16 = 445,
        share: String,
        username: String = "",
        password: String = "",
        domain: String = "",
        relativePath: String
    ) async throws -> (sessionId: String, proxyUrl: URL) {
        let probeClient = try await Smb2Client.connect(
            host: host,
            port: smbPort,
            share: share,
            username: username,
            password: password,
            domain: domain
        )
        let probedSize: Int64
        do {
            let handle = try await probeClient.openFile(relativePath)
            probedSize = handle.size
            await probeClient.closeFile(handle)
            await probeClient.close()
        } catch {
            await probeClient.close()
            throw error
        }

        let boundPort = try await startIfNeeded()
        let token = Self.generateRandomHex(byteCount: 16)
        let target = Target(
            host: host,
            port: smbPort,
            share: share,
            username: username,
            password: password,
            domain: domain,
            relativePath: relativePath,
            fileSize: probedSize
        )

        lock.lock()
        targetsByToken[token] = target
        tokenOrder.append(token)
        while tokenOrder.count > maxRetainedSessions {
            let oldest = tokenOrder.removeFirst()
            targetsByToken.removeValue(forKey: oldest)
        }
        lock.unlock()

        let normalizedPath = relativePath.replacingOccurrences(of: "\\", with: "/")
        let rawLeaf = (normalizedPath as NSString).lastPathComponent
        let cleanLeaf = rawLeaf.isEmpty ? "media.mp4" : rawLeaf
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        let encodedLeaf = cleanLeaf.addingPercentEncoding(withAllowedCharacters: allowed) ?? "media.mp4"
        guard let url = URL(string: "http://127.0.0.1:\(boundPort)/smb/\(token)/\(encodedLeaf)") else {
            revokeSession(token)
            throw MarcoError.networkFailure("无法构造 SMB 本地代理播放地址")
        }
        return (token, url)
    }

    public func revokeSession(_ sessionId: String) {
        lock.lock()
        targetsByToken.removeValue(forKey: sessionId)
        tokenOrder.removeAll { $0 == sessionId }
        lock.unlock()
    }

    public func stop() {
        lock.lock()
        let activeListener = listener
        listener = nil
        port = 0
        targetsByToken.removeAll()
        tokenOrder.removeAll()
        let running = Array(activeTasks.values)
        activeTasks.removeAll()
        lock.unlock()

        for task in running {
            task.cancel()
        }
        activeListener?.cancel()
    }

    private func startIfNeeded() async throws -> UInt16 {
        lock.lock()
        let existing = (listener != nil && port > 0) ? port : nil
        lock.unlock()
        if let existing = existing {
            return existing
        }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let nwListener = try NWListener(using: params)
        let boundPort: UInt16 = try await withCheckedThrowingContinuation { cont in
            let once = MarcoOnceFlag()
            nwListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard once.tryClaim() else { return }
                    if let p = nwListener.port?.rawValue, p > 0 {
                        cont.resume(returning: p)
                    } else {
                        cont.resume(throwing: MarcoError.networkFailure("SMB 代理端口分配失败"))
                    }
                case .failed(let err):
                    guard once.tryClaim() else { return }
                    cont.resume(throwing: MarcoError.networkFailure("SMB 代理启动失败：\(err)"))
                case .cancelled:
                    guard once.tryClaim() else { return }
                    cont.resume(throwing: MarcoError.cancelled)
                default:
                    break
                }
            }
            nwListener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            nwListener.start(queue: queue)
        }

        lock.lock()
        if let prev = listener, prev !== nwListener {
            prev.cancel()
        }
        listener = nwListener
        port = boundPort
        lock.unlock()
        return boundPort
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHeaders(connection: connection, buffer: Data())
    }

    private func receiveHeaders(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self = self else {
                connection.cancel()
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            var next = buffer
            if let data = data, !data.isEmpty {
                next.append(data)
            }
            let delimiter = Data("\r\n\r\n".utf8)
            if let range = next.range(of: delimiter) {
                let headerText = String(decoding: next.subdata(in: 0..<range.lowerBound), as: UTF8.self)
                let taskId = UUID()
                let streamTask = Task { [weak self] in
                    guard let self = self else {
                        connection.cancel()
                        return
                    }
                    await self.processRequest(headerText: headerText, connection: connection)
                    self.removeActiveTask(taskId)
                }
                self.storeActiveTask(taskId, task: streamTask)
                connection.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .failed, .cancelled:
                        streamTask.cancel()
                        self?.removeActiveTask(taskId)
                    default:
                        break
                    }
                }
                return
            }
            if isComplete || next.count > 65_536 {
                connection.cancel()
                return
            }
            self.receiveHeaders(connection: connection, buffer: next)
        }
    }

    private func processRequest(headerText: String, connection: NWConnection) async {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let firstLine = lines.first else {
            sendSimpleError(connection: connection, status: "400 Bad Request")
            return
        }
        let parts = firstLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            sendSimpleError(connection: connection, status: "400 Bad Request")
            return
        }
        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        guard method == "GET" || method == "HEAD" else {
            sendSimpleError(connection: connection, status: "405 Method Not Allowed")
            return
        }

        let pathOnly = rawTarget.components(separatedBy: "?").first ?? rawTarget
        let segments = pathOnly.split(separator: "/").map(String.init)
        guard segments.count >= 2, segments[0] == "smb" else {
            sendSimpleError(connection: connection, status: "404 Not Found")
            return
        }
        let token = segments[1]

        lock.lock()
        let target = targetsByToken[token]
        lock.unlock()
        guard let target = target else {
            sendSimpleError(connection: connection, status: "404 Not Found")
            return
        }

        var rangeHeader: String?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            if line[..<colon].trimmingCharacters(in: .whitespaces).lowercased() == "range" {
                rangeHeader = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                break
            }
        }

        let total = max(Int64(0), target.fileSize)
        var reqStart: Int64 = 0
        var reqEnd: Int64 = max(Int64(0), total - 1)
        var isRange = false

        if let rawRange = rangeHeader, rawRange.lowercased().hasPrefix("bytes="), total > 0 {
            let spec = String(rawRange.dropFirst(6)).components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
            let bounds = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard bounds.count == 2 else {
                sendRangeNotSatisfiable(connection: connection, total: total)
                return
            }
            if !bounds[0].isEmpty {
                guard let s = Int64(bounds[0]), s >= 0, s < total else {
                    sendRangeNotSatisfiable(connection: connection, total: total)
                    return
                }
                let e: Int64
                if bounds[1].isEmpty {
                    e = total - 1
                } else if let parsedEnd = Int64(bounds[1]) {
                    e = min(parsedEnd, total - 1)
                } else {
                    sendRangeNotSatisfiable(connection: connection, total: total)
                    return
                }
                guard e >= s else {
                    sendRangeNotSatisfiable(connection: connection, total: total)
                    return
                }
                reqStart = s
                reqEnd = e
                isRange = true
            } else if !bounds[1].isEmpty, let suffix = Int64(bounds[1]), suffix > 0 {
                reqStart = max(Int64(0), total - suffix)
                reqEnd = total - 1
                isRange = true
            } else {
                sendRangeNotSatisfiable(connection: connection, total: total)
                return
            }
        }

        let contentLen = total > 0 ? (reqEnd - reqStart + 1) : 0
        let mimeType = Self.inferMimeType(for: target.relativePath)

        var hdrLines = [
            "HTTP/1.1 \(isRange ? "206 Partial Content" : "200 OK")",
            "Accept-Ranges: bytes",
            "Content-Type: \(mimeType)",
            "Content-Length: \(contentLen)",
            "Cache-Control: no-store",
            "Connection: close",
        ]
        if isRange {
            hdrLines.append("Content-Range: bytes \(reqStart)-\(reqEnd)/\(total)")
        }
        let headerData = Data((hdrLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)

        if method == "HEAD" || contentLen == 0 {
            _ = await sendData(headerData, on: connection)
            connection.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
            return
        }

        let client: Smb2Client
        let handle: Smb2FileHandle
        do {
            client = try await Smb2Client.connect(
                host: target.host,
                port: target.port,
                share: target.share,
                username: target.username,
                password: target.password,
                domain: target.domain
            )
            do {
                handle = try await client.openFile(target.relativePath)
            } catch {
                await client.close()
                throw error
            }
        } catch {
            sendSimpleError(connection: connection, status: "502 Bad Gateway")
            return
        }

        let sentHeaders = await sendData(headerData, on: connection)
        if sentHeaders {
            let pipe = SmbReadAheadPipe(capacityBytes: 1_048_576)
            let producerTask = Task {
                let chunkSize = 262_144
                var offset = reqStart
                var remaining = contentLen
                while remaining > 0 && !Task.isCancelled {
                    let toRead = Int(min(remaining, Int64(chunkSize)))
                    guard let chunk = try? await client.readFileChunk(
                        handle: handle,
                        offset: UInt64(offset),
                        length: toRead
                    ), !chunk.isEmpty else {
                        break
                    }
                    let accepted = await pipe.push(chunk)
                    if !accepted { break }
                    offset += Int64(chunk.count)
                    remaining -= Int64(chunk.count)
                }
                await pipe.finish()
            }

            while !Task.isCancelled {
                guard let chunk = await pipe.pop() else { break }
                let ok = await sendData(chunk, on: connection)
                if !ok { break }
            }
            await pipe.finish()
            producerTask.cancel()
            await producerTask.value
        }

        await client.closeFile(handle)
        await client.close()
        connection.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func sendData(_ data: Data, on connection: NWConnection) async -> Bool {
        await withCheckedContinuation { cont in
            connection.send(content: data, completion: .contentProcessed { err in
                cont.resume(returning: err == nil)
            })
        }
    }

    private func sendSimpleError(connection: NWConnection, status: String) {
        let raw = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(raw.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func sendRangeNotSatisfiable(connection: NWConnection, total: Int64) {
        let raw = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(total)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(raw.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func storeActiveTask(_ id: UUID, task: Task<Void, Never>) {
        lock.lock()
        activeTasks[id] = task
        lock.unlock()
    }

    private func removeActiveTask(_ id: UUID) {
        lock.lock()
        activeTasks.removeValue(forKey: id)
        lock.unlock()
    }

    private static func inferMimeType(for path: String) -> String {
        let ext = (path.replacingOccurrences(of: "\\", with: "/") as NSString).pathExtension.lowercased()
        switch ext {
        case "mp4", "m4v": return "video/mp4"
        case "mkv": return "video/x-matroska"
        case "mov": return "video/quicktime"
        case "ts", "m2ts": return "video/mp2t"
        case "webm": return "video/webm"
        case "flv": return "video/x-flv"
        case "avi": return "video/x-msvideo"
        case "m3u8": return "application/vnd.apple.mpegurl"
        case "iso": return "application/octet-stream"
        default: return "application/octet-stream"
        }
    }

    private static func generateRandomHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Bounded 1 MiB producer-consumer read-ahead buffer decoupling SMB2 reads from NWConnection writes.
private actor SmbReadAheadPipe {
    private let capacityBytes: Int
    private var queue: [Data] = []
    private var bufferedBytes = 0
    private var finished = false
    private var producerWaiter: CheckedContinuation<Bool, Never>?
    private var consumerWaiter: CheckedContinuation<Data?, Never>?

    init(capacityBytes: Int = 1_048_576) {
        self.capacityBytes = max(65_536, capacityBytes)
    }

    func push(_ chunk: Data) async -> Bool {
        guard !finished else { return false }
        if let consumer = consumerWaiter {
            consumerWaiter = nil
            consumer.resume(returning: chunk)
            return true
        }
        queue.append(chunk)
        bufferedBytes += chunk.count
        if bufferedBytes >= capacityBytes && !finished {
            return await withCheckedContinuation { cont in
                if finished || bufferedBytes < capacityBytes {
                    cont.resume(returning: !finished)
                } else {
                    producerWaiter = cont
                }
            }
        }
        return !finished
    }

    func pop() async -> Data? {
        if !queue.isEmpty {
            let chunk = queue.removeFirst()
            bufferedBytes = max(0, bufferedBytes - chunk.count)
            if bufferedBytes < capacityBytes, let producer = producerWaiter {
                producerWaiter = nil
                producer.resume(returning: !finished)
            }
            return chunk
        }
        if finished { return nil }
        return await withCheckedContinuation { cont in
            if !queue.isEmpty {
                let chunk = queue.removeFirst()
                bufferedBytes = max(0, bufferedBytes - chunk.count)
                if bufferedBytes < capacityBytes, let producer = producerWaiter {
                    producerWaiter = nil
                    producer.resume(returning: !finished)
                }
                cont.resume(returning: chunk)
            } else if finished {
                cont.resume(returning: nil)
            } else {
                consumerWaiter = cont
            }
        }
    }

    func finish() {
        guard !finished else { return }
        finished = true
        if let producer = producerWaiter {
            producerWaiter = nil
            producer.resume(returning: false)
        }
        if let consumer = consumerWaiter {
            consumerWaiter = nil
            consumer.resume(returning: nil)
        }
    }
}

/// Direct SMB2 random-access `IsoRangeReader` for streaming Blu-ray / DVD `.iso` images
/// directly off an SMB share without double HTTP loopback proxying.
public actor SmbIsoRangeReader: IsoRangeReader {
    private let host: String
    private let port: UInt16
    private let share: String
    private let username: String
    private let password: String
    private let domain: String
    private let relativePath: String

    private var client: Smb2Client?
    private var handle: Smb2FileHandle?
    private var cachedLength: Int64?
    private var closed = false

    public init(
        host: String,
        port: UInt16 = 445,
        share: String,
        username: String = "",
        password: String = "",
        domain: String = "",
        relativePath: String
    ) {
        self.host = host
        self.port = port
        self.share = share
        self.username = username
        self.password = password
        self.domain = domain
        self.relativePath = relativePath
    }

    private func ensureOpen() async throws -> (client: Smb2Client, handle: Smb2FileHandle) {
        guard !closed else { throw Smb2Error("SMB ISO 读取器已关闭") }
        if let c = client, let h = handle {
            return (c, h)
        }
        let connected = try await Smb2Client.connect(
            host: host,
            port: port,
            share: share,
            username: username,
            password: password,
            domain: domain
        )
        do {
            let opened = try await connected.openFile(relativePath)
            self.client = connected
            self.handle = opened
            self.cachedLength = opened.size
            return (connected, opened)
        } catch {
            await connected.close()
            throw error
        }
    }

    private func resetConnection() async {
        if let c = client {
            if let h = handle {
                await c.closeFile(h)
            }
            await c.close()
        }
        client = nil
        handle = nil
    }

    public func totalLength() async throws -> Int64? {
        if let len = cachedLength { return len }
        _ = try await ensureOpen()
        return cachedLength
    }

    public func readAt(offset: Int64, length: Int) async throws -> Data {
        guard offset >= 0, length > 0 else { return Data() }
        var lastError: Error?
        for attempt in 0..<2 {
            do {
                let (c, h) = try await ensureOpen()
                let total = cachedLength ?? h.size
                guard offset < total else { return Data() }
                let targetLen = Int(min(Int64(length), total - offset))
                var collected = Data()
                collected.reserveCapacity(targetLen)
                var curOffset = UInt64(offset)
                while collected.count < targetLen {
                    try Task.checkCancellation()
                    let remaining = targetLen - collected.count
                    let chunk = try await c.readFileChunk(
                        handle: h,
                        offset: curOffset,
                        length: remaining
                    )
                    if chunk.isEmpty { break }
                    collected.append(chunk)
                    curOffset += UInt64(chunk.count)
                }
                return collected
            } catch {
                lastError = error
                if Task.isCancelled || attempt > 0 { break }
                await resetConnection()
            }
        }
        throw lastError ?? Smb2Error("读取 SMB ISO 数据失败")
    }

    public func close() async {
        closed = true
        await resetConnection()
    }
}
