// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CoreFoundation
import CryptoKit
import Foundation
import Network
import Security
#if canImport(MarcoNativeBridges)
import MarcoNativeBridges
#endif

public struct PythonRuntimeStatus: Equatable, Sendable {
    public let ready: Bool
    public let backend: String
    public let version: String
    public let maxSessions: Int

    public init(ready: Bool, backend: String, version: String, maxSessions: Int = 2) {
        self.ready = ready
        self.backend = backend
        self.version = version
        self.maxSessions = maxSessions
    }
}

public struct PythonPackageDescriptor: Sendable {
    public let entryModule: String
    public let files: [String: Data]
    public let extensionValue: String
    public let remoteUrl: String?
    public let remoteHeaders: [String: String]

    public init(
        entryModule: String,
        files: [String: Data],
        extensionValue: String = "",
        remoteUrl: String? = nil,
        remoteHeaders: [String: String] = [:]
    ) throws {
        guard !files.isEmpty, files.count <= 256,
              files[entryModule] != nil,
              entryModule.hasSuffix(".py"),
              extensionValue.utf8.count <= 64 * 1024
        else {
            throw MarcoError.invalidFormat("无效的 Python 片源包结构")
        }
        var totalBytes = 0
        for (name, data) in files {
            guard !name.isEmpty, name.count <= 1024,
                  !name.hasPrefix("/"),
                  !name.contains("\\"),
                  !name.contains(":"),
                  data.count <= 2 * 1024 * 1024
            else {
                throw MarcoError.invalidFormat("Python 片源包内包含非法文件路径或过大文件")
            }
            let segs = name.split(separator: "/").map(String.init)
            if segs.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) {
                throw MarcoError.invalidFormat("Python 片源包路径包含非法目录跳转")
            }
            totalBytes += data.count
        }
        guard totalBytes <= 6 * 1024 * 1024 else {
            throw MarcoError.invalidFormat("Python 片源包总大小超过 6 MB 限制")
        }
        self.entryModule = entryModule
        self.files = files
        self.extensionValue = extensionValue
        self.remoteUrl = remoteUrl
        self.remoteHeaders = remoteHeaders
    }
}

public protocol PythonNativeBridgeTransport: Sendable {
    var isAvailable: Bool { get }
    func capabilities() -> PythonRuntimeStatus
    func openSession(
        sessionId: String,
        package: PythonPackageDescriptor,
        proxyBaseURL: String?
    ) async throws
    func callSession(
        sessionId: String,
        callId: String,
        method: String,
        argumentsJSON: String,
        timeoutMs: Int
    ) async throws -> String
    func cancelCall(sessionId: String, callId: String)
    func closeSession(sessionId: String) async
}

private final class PythonBridgePrivacyGate: @unchecked Sendable {
    private let lock = NSLock()
    private var privateSessionIds: Set<String> = []
    private var activePrivateCallCount: Int = 0
    private var activeStorage: IOSStorageManager = .shared

    func setStorage(_ storage: IOSStorageManager) {
        lock.lock()
        activeStorage = storage
        lock.unlock()
    }

    func currentStorage() -> IOSStorageManager {
        lock.lock()
        defer { lock.unlock() }
        return activeStorage
    }

    func markSession(_ sessionId: String, isPrivate: Bool) {
        lock.lock()
        if isPrivate {
            privateSessionIds.insert(sessionId)
        } else {
            privateSessionIds.remove(sessionId)
        }
        lock.unlock()
    }

    func removeSession(_ sessionId: String) {
        lock.lock()
        privateSessionIds.remove(sessionId)
        lock.unlock()
    }

    func clearSessions() {
        lock.lock()
        privateSessionIds.removeAll()
        lock.unlock()
    }

    func isPrivateSession(_ sessionId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return privateSessionIds.contains(sessionId)
    }

    func beginPrivateCall() {
        lock.lock()
        activePrivateCallCount += 1
        lock.unlock()
    }

    func endPrivateCall() {
        lock.lock()
        if activePrivateCallCount > 0 {
            activePrivateCallCount -= 1
        }
        lock.unlock()
    }

    var isPrivateCallActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return activePrivateCallCount > 0
    }
}

#if canImport(MarcoNativeBridges)
private final class NativeBridgePythonTransport: PythonNativeBridgeTransport {
    private let privacyGate: PythonBridgePrivacyGate

    init(privacyGate: PythonBridgePrivacyGate) {
        self.privacyGate = privacyGate
        Self.installBridgeHandlers(privacyGate: privacyGate)
    }

    private static func installBridgeHandlers(privacyGate: PythonBridgePrivacyGate) {
        MMPythonNativeBridge.setVirtualConfigHandler { urlString in
            guard !privacyGate.isPrivateCallActive else { return nil }
            let storage = privacyGate.currentStorage()
            guard let payload = PythonSourceHost.virtualLocalConfigResponse(
                for: urlString,
                isPrivate: false,
                storage: storage
            ) else {
                return nil
            }
            return [
                "body": payload.data,
                "contentType": payload.contentType,
            ]
        }
        MMPythonNativeBridge.setRemoteConfigOverlayHandler { urlString, responseData in
            guard !privacyGate.isPrivateCallActive else { return nil }
            let storage = privacyGate.currentStorage()
            guard NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(urlString) else {
                return nil
            }
            let overlaid = PythonSourceHost.overlayRemoteConfigData(
                responseData,
                urlString: urlString,
                isPrivate: false,
                storage: storage
            )
            return overlaid == responseData ? nil : overlaid
        }
    }

    var isAvailable: Bool {
        MMPythonNativeBridge.isRuntimeAvailable()
    }

    func capabilities() -> PythonRuntimeStatus {
        guard isAvailable else {
            return PythonRuntimeStatus(ready: false, backend: "cpython-unavailable", version: "", maxSessions: 0)
        }
        let caps = MMPythonNativeBridge.capabilities()
        let runtime = (caps["runtime"] as? String) ?? "3.14"
        let maxSess = (caps["maxSessions"] as? NSNumber)?.intValue ?? 2
        return PythonRuntimeStatus(ready: true, backend: "cpython-3.14-ios", version: runtime, maxSessions: max(1, maxSess))
    }

    func openSession(
        sessionId: String,
        package: PythonPackageDescriptor,
        proxyBaseURL: String?
    ) async throws {
        guard isAvailable else {
            throw MarcoError.unsupported("当前轻量版未嵌入 CPython 运行库，请安装完整版 IPA")
        }
        var remoteDesc: [String: Any]?
        if let rUrl = package.remoteUrl, !rUrl.isEmpty {
            remoteDesc = ["url": rUrl, "headers": package.remoteHeaders]
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            MMPythonNativeBridge.openSession(
                withSessionId: sessionId,
                packageFiles: package.files,
                entryModule: package.entryModule,
                extension: package.extensionValue,
                proxyBaseURL: proxyBaseURL,
                remoteDescriptor: remoteDesc
            ) { _, error in
                if let error = error {
                    cont.resume(throwing: MarcoError.scriptExecutionFailed(error.localizedDescription))
                } else {
                    cont.resume(returning: ())
                }
            }
        }
    }

    func callSession(
        sessionId: String,
        callId: String,
        method: String,
        argumentsJSON: String,
        timeoutMs: Int
    ) async throws -> String {
        guard isAvailable else {
            throw MarcoError.unsupported("当前轻量版未嵌入 CPython 运行库，请安装完整版 IPA")
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
                MMPythonNativeBridge.callSession(
                    withSessionId: sessionId,
                    callId: callId,
                    method: method,
                    argumentsJSON: argumentsJSON,
                    timeoutMs: timeoutMs
                ) { jsonResult, error in
                    if let error = error {
                        let nsError = error as NSError
                        let codeStr = (nsError.userInfo["code"] as? String) ?? ""
                        let desc = error.localizedDescription
                        if codeStr == "cancelled" || Task.isCancelled {
                            cont.resume(throwing: CancellationError())
                        } else if !codeStr.isEmpty && !desc.lowercased().contains(codeStr.lowercased()) {
                            cont.resume(throwing: MarcoError.scriptExecutionFailed("\(codeStr) (\(nsError.code)): \(desc)"))
                        } else {
                            cont.resume(throwing: MarcoError.scriptExecutionFailed(desc))
                        }
                    } else {
                        cont.resume(returning: jsonResult ?? "{}")
                    }
                }
            }
        } onCancel: {
            MMPythonNativeBridge.cancelCall(withSessionId: sessionId, callId: callId)
        }
    }

    func cancelCall(sessionId: String, callId: String) {
        if isAvailable {
            MMPythonNativeBridge.cancelCall(withSessionId: sessionId, callId: callId)
        }
    }

    func closeSession(sessionId: String) async {
        guard isAvailable else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            MMPythonNativeBridge.closeSession(withSessionId: sessionId) {
                cont.resume()
            }
        }
    }
}
#endif

private final class UnavailablePythonTransport: PythonNativeBridgeTransport {
    var isAvailable: Bool { false }

    func capabilities() -> PythonRuntimeStatus {
        PythonRuntimeStatus(ready: false, backend: "cpython-unavailable", version: "", maxSessions: 0)
    }

    func openSession(sessionId: String, package: PythonPackageDescriptor, proxyBaseURL: String?) async throws {
        throw MarcoError.unsupported("当前构建未启用 CPython 运行时")
    }

    func callSession(sessionId: String, callId: String, method: String, argumentsJSON: String, timeoutMs: Int) async throws -> String {
        throw MarcoError.unsupported("当前构建未启用 CPython 运行时")
    }

    func cancelCall(sessionId: String, callId: String) {}
    func closeSession(sessionId: String) async {}
}

// MARK: - Embedded Loopback HTTP Proxy for Python Spiders

public struct PythonProxyDecodedResponse: Equatable, Sendable {
    public let statusCode: Int
    public let contentType: String
    public let body: Data
    public let headers: [String: String]

    public init(statusCode: Int, contentType: String, body: Data, headers: [String: String] = [:]) {
        self.statusCode = statusCode
        self.contentType = contentType
        self.body = body
        self.headers = headers
    }
}

/// Loopback-only (`127.0.0.1:0`) `NWListener` HTTP proxy serving Python Spider `localProxy` / `proxy`
/// callbacks at `/_spider/<43charToken>/proxy?do=py&siteKey=<token>`.
public final class PythonLocalProxyServer: @unchecked Sendable {
    public typealias ProxyRequestHandler = @Sendable (_ params: [String: String]) async throws -> String

    public static let maxResponseBytes = 6 * 1024 * 1024
    private static let maxHeaderBytes = 16 * 1024
    private static let hopHeaders: Set<String> = [
        "connection",
        "keep-alive",
        "proxy-authenticate",
        "proxy-authorization",
        "te",
        "trailer",
        "transfer-encoding",
        "upgrade",
        "content-length",
    ]
    private static let headerTokenRegex = try! NSRegularExpression(
        pattern: #"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$"#
    )
    private static let mimeRegex = try! NSRegularExpression(
        pattern: #"^[!#$%&'*+.^_`|~0-9A-Za-z-]+/[!#$%&'*+.^_`|~0-9A-Za-z-]+(?: *;[^\r\n]*)?$"#
    )

    private let queue = DispatchQueue(label: "com.pilipala.marcoMovie.ios.python-proxy")
    private let lock = NSLock()
    private var listener: NWListener?
    private var port: UInt16 = 0
    private var handlersByToken: [String: ProxyRequestHandler] = [:]
    private var privateTokens: Set<String> = []
    private var storageByToken: [String: IOSStorageManager] = [:]

    public init() {}

    deinit {
        stop()
    }

    public var listeningPort: UInt16 {
        lock.lock()
        defer { lock.unlock() }
        return port
    }

    /// Generates a 43-character URL-safe Base64 token (32 cryptographically random bytes, unpadded).
    public static func generateUrlSafeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Registers a per-session Python proxy callback and returns `(token, proxyBaseURL)`
    /// matching `MMPythonNativeBridge.mm` (`MMValidateProxyURL`) and `host.py` (`_validate_proxy`).
    public func register(
        isPrivate: Bool = false,
        storage: IOSStorageManager = .shared,
        handler: @escaping ProxyRequestHandler
    ) async throws -> (token: String, proxyBaseURL: String) {
        let boundPort = try await startIfNeeded()
        var token = Self.generateUrlSafeToken()
        lock.lock()
        while handlersByToken[token] != nil {
            token = Self.generateUrlSafeToken()
        }
        handlersByToken[token] = handler
        if isPrivate {
            privateTokens.insert(token)
        }
        storageByToken[token] = storage
        lock.unlock()
        let urlString = "http://127.0.0.1:\(boundPort)/_spider/\(token)/proxy?do=py&siteKey=\(token)"
        return (token, urlString)
    }

    public func unregister(token: String) {
        lock.lock()
        handlersByToken.removeValue(forKey: token)
        privateTokens.remove(token)
        storageByToken.removeValue(forKey: token)
        lock.unlock()
    }

    public func stop() {
        lock.lock()
        let active = listener
        listener = nil
        port = 0
        handlersByToken.removeAll()
        privateTokens.removeAll()
        storageByToken.removeAll()
        lock.unlock()
        active?.cancel()
    }

    /// Decodes the TVBox/FongMi `[status, mime, body, headers?, isBase64?]` JSON tuple returned by `proxy`.
    public static func decodeProxyResponse(_ rawJson: String) throws -> PythonProxyDecodedResponse {
        guard let data = rawJson.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [Any],
              (3...5).contains(arr.count)
        else {
            throw MarcoError.invalidFormat("Python 代理响应不是有效的 [status, mime, body, ...] 元组")
        }

        guard let statusNum = arr[0] as? NSNumber,
              CFGetTypeID(statusNum) != CFBooleanGetTypeID()
        else {
            throw MarcoError.invalidFormat("Python 代理响应状态码无效")
        }
        let status = statusNum.intValue
        guard (200...599).contains(status) else {
            throw MarcoError.invalidFormat("Python 代理响应状态码越界 (\(status))")
        }

        guard let mime = arr[1] as? String,
              !mime.isEmpty,
              mime.count <= 256,
              !mime.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value >= 0x7F }),
              mimeRegex.firstMatch(in: mime, range: NSRange(mime.startIndex..., in: mime)) != nil
        else {
            throw MarcoError.invalidFormat("Python 代理响应 MIME 类型无效")
        }

        var isBase64 = false
        if arr.count == 5 {
            if let b = arr[4] as? Bool {
                isBase64 = b
            } else if let n = arr[4] as? NSNumber {
                let v = n.intValue
                guard v == 0 || v == 1 else {
                    throw MarcoError.invalidFormat("Python 代理响应 Base64 标记无效")
                }
                isBase64 = (v == 1)
            } else {
                throw MarcoError.invalidFormat("Python 代理响应 Base64 标记类型无效")
            }
        }

        var headers: [String: String] = [:]
        if arr.count >= 4, !(arr[3] is NSNull) {
            guard let rawHeaders = arr[3] as? [String: Any], rawHeaders.count <= 64 else {
                throw MarcoError.invalidFormat("Python 代理响应头格式无效")
            }
            var seenLower = Set<String>()
            var totalHeaderBytes = 0
            for (k, rawV) in rawHeaders {
                guard let v = rawV as? String,
                      headerTokenRegex.firstMatch(in: k, range: NSRange(k.startIndex..., in: k)) != nil,
                      !v.unicodeScalars.contains(where: { ($0.value < 0x20 && $0.value != 0x09) || $0.value == 0x7F || $0.value > 0xFF })
                else {
                    throw MarcoError.invalidFormat("Python 代理响应头包含非法字符")
                }
                let lk = k.lowercased()
                guard seenLower.insert(lk).inserted else {
                    throw MarcoError.invalidFormat("Python 代理响应头包含重复字段")
                }
                totalHeaderBytes += k.utf8.count + v.utf8.count
                guard totalHeaderBytes <= maxHeaderBytes else {
                    throw MarcoError.invalidFormat("Python 代理响应头体积超限")
                }
                headers[k] = v
            }
        }

        let bodyData: Data
        if let byteNums = arr[2] as? [NSNumber] {
            guard byteNums.count <= maxResponseBytes else {
                throw MarcoError.invalidFormat("Python 代理二进制响应过大")
            }
            var bytes = [UInt8]()
            bytes.reserveCapacity(byteNums.count)
            for num in byteNums {
                let iv = num.intValue
                guard CFGetTypeID(num) != CFBooleanGetTypeID(), (0...255).contains(iv) else {
                    throw MarcoError.invalidFormat("Python 代理字节数组包含非法字节值")
                }
                bytes.append(UInt8(iv))
            }
            bodyData = Data(bytes)
        } else if let strBody = arr[2] as? String {
            if isBase64 {
                var b64Text = strBody
                if b64Text.hasPrefix("data:"), let commaIdx = b64Text.firstIndex(of: ",") {
                    b64Text = String(b64Text[b64Text.index(after: commaIdx)...])
                }
                let cleaned = b64Text.replacingOccurrences(of: " ", with: "")
                    .replacingOccurrences(of: "\t", with: "")
                    .replacingOccurrences(of: "\r", with: "")
                    .replacingOccurrences(of: "\n", with: "")
                guard let decoded = Data(base64Encoded: cleaned), decoded.count <= maxResponseBytes else {
                    throw MarcoError.invalidFormat("Python 代理 Base64 正文无效或过大")
                }
                bodyData = decoded
            } else {
                let utf8Data = Data(strBody.utf8)
                guard utf8Data.count <= maxResponseBytes else {
                    throw MarcoError.invalidFormat("Python 代理文本正文过大")
                }
                bodyData = utf8Data
            }
        } else {
            throw MarcoError.invalidFormat("Python 代理正文必须是文本或字节数组")
        }

        return PythonProxyDecodedResponse(
            statusCode: status,
            contentType: mime,
            body: bodyData,
            headers: headers
        )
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
                        cont.resume(throwing: MarcoError.networkFailure("Python 本地代理未能分配端口"))
                    }
                case .failed(let err):
                    guard once.tryClaim() else { return }
                    cont.resume(throwing: MarcoError.networkFailure("Python 本地代理启动失败：\(err)"))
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
        if let prev = self.listener, prev !== nwListener {
            prev.cancel()
        }
        self.listener = nwListener
        self.port = boundPort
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
                Task {
                    await self.processRequest(headerText: headerText, connection: connection)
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
            sendError(connection: connection, status: "400 Bad Request")
            return
        }
        let parts = firstLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            sendError(connection: connection, status: "400 Bad Request")
            return
        }
        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        guard method == "GET" || method == "HEAD" else {
            sendError(connection: connection, status: "405 Method Not Allowed", extraHeaders: ["Allow": "GET, HEAD"])
            return
        }
        guard rawTarget.hasPrefix("/"), rawTarget.count <= 8192 else {
            sendError(connection: connection, status: "400 Bad Request")
            return
        }

        var rawHeaders: [String: String] = [:]
        var headerBytes = 0
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let k = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headerBytes += k.utf8.count + v.utf8.count
            if rawHeaders.count >= 64 || headerBytes > Self.maxHeaderBytes {
                sendError(connection: connection, status: "431 Request Header Fields Too Large")
                return
            }
            if let existing = rawHeaders[k] {
                rawHeaders[k] = "\(existing), \(v)"
            } else {
                rawHeaders[k] = v
            }
        }

        if rawHeaders["origin"] != nil {
            sendError(connection: connection, status: "403 Forbidden")
            return
        }

        let currentPort = listeningPort
        if let hostHdr = rawHeaders["host"]?.lowercased(),
           hostHdr != "127.0.0.1:\(currentPort)" && hostHdr != "localhost:\(currentPort)"
        {
            sendError(connection: connection, status: "403 Forbidden")
            return
        }

        guard let comps = URLComponents(string: "http://127.0.0.1:\(currentPort)\(rawTarget)") else {
            sendError(connection: connection, status: "400 Bad Request")
            return
        }
        let segments = comps.path.split(separator: "/").map(String.init)
        if let firstSeg = segments.first?.lowercased(),
           firstSeg == "file",
           !segments.contains(where: { $0 == "." || $0 == ".." })
        {
            let querySiteKey = comps.queryItems?.first(where: { $0.name.lowercased() == "sitekey" })?.value
            let (isPrivateRequest, resolvedStorage): (Bool, IOSStorageManager) = {
                lock.lock()
                defer { lock.unlock() }
                if let sk = querySiteKey, privateTokens.contains(sk) {
                    return (true, .shared)
                }
                if !privateTokens.isEmpty && privateTokens.count >= handlersByToken.count {
                    return (true, .shared)
                }
                if let sk = querySiteKey, let st = storageByToken[sk] {
                    return (false, st)
                }
                if let nonPrivateTok = handlersByToken.keys.first(where: { !privateTokens.contains($0) }),
                   let st = storageByToken[nonPrivateTok]
                {
                    return (false, st)
                }
                return (false, .shared)
            }()
            if isPrivateRequest {
                sendError(connection: connection, status: "403 Forbidden")
                return
            }
            var virtualUrl = "http://127.0.0.1:9978\(comps.path)"
            if let query = comps.percentEncodedQuery, !query.isEmpty {
                virtualUrl += "?\(query)"
            }
            if let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(
                for: virtualUrl,
                storage: resolvedStorage
            ) {
                let decoded = PythonProxyDecodedResponse(
                    statusCode: 200,
                    contentType: virtual.contentType,
                    body: virtual.data
                )
                sendDecodedResponse(
                    decoded,
                    method: method,
                    requestRange: rawHeaders["range"],
                    connection: connection
                )
                return
            }
        }
        guard segments.count >= 3,
              segments[0] == "_spider",
              !segments.contains(where: { $0 == "." || $0 == ".." })
        else {
            sendError(connection: connection, status: "404 Not Found")
            return
        }

        let token = segments[1]
        lock.lock()
        let handler = handlersByToken[token]
        let isPrivateToken = privateTokens.contains(token)
        let tokenStorage = storageByToken[token] ?? .shared
        lock.unlock()
        guard let handler = handler else {
            sendError(connection: connection, status: "404 Not Found")
            return
        }

        if segments.count >= 4 && segments[2].lowercased() == "file" {
            if isPrivateToken {
                sendError(connection: connection, status: "403 Forbidden")
                return
            }
            let tail = segments.dropFirst(3).joined(separator: "/")
            let virtualUrl = "http://127.0.0.1:9978/file/\(tail)"
            if let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(
                for: virtualUrl,
                storage: tokenStorage
            ) {
                let decoded = PythonProxyDecodedResponse(
                    statusCode: 200,
                    contentType: virtual.contentType,
                    body: virtual.data
                )
                sendDecodedResponse(
                    decoded,
                    method: method,
                    requestRange: rawHeaders["range"],
                    connection: connection
                )
                return
            }
        }

        var params: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            params[item.name] = item.value ?? ""
        }

        let connectionTokens = Set(
            (rawHeaders["connection"] ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        )
        for (k, v) in rawHeaders {
            if Self.hopHeaders.contains(k) || connectionTokens.contains(k) || k == "host" {
                continue
            }
            params[k] = v
        }
        if let proxyOrigin = params.removeValue(forKey: "x-marcomovie-proxy-origin") {
            params["origin"] = proxyOrigin
        }
        params["method"] = method
        let subPath = "/" + segments.dropFirst(2).joined(separator: "/")
        if subPath != "/proxy" && params["path"] == nil {
            params["path"] = subPath
        }

        do {
            let rawResult = try await handler(params)
            let decoded = try Self.decodeProxyResponse(rawResult)
            sendDecodedResponse(
                decoded,
                method: method,
                requestRange: rawHeaders["range"],
                connection: connection
            )
        } catch {
            sendError(connection: connection, status: "502 Bad Gateway")
        }
    }

    private func sendDecodedResponse(
        _ decoded: PythonProxyDecodedResponse,
        method: String,
        requestRange: String?,
        connection: NWConnection
    ) {
        var outHeaders: [String: String] = [:]
        let respConnTokens = Set(
            decoded.headers
                .first(where: { $0.key.lowercased() == "connection" })?.value
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? []
        )
        for (k, v) in decoded.headers {
            let lk = k.lowercased()
            if Self.hopHeaders.contains(lk)
                || respConnTokens.contains(lk)
                || lk == "set-cookie"
                || lk == "set-cookie2"
                || lk == "content-type"
                || lk.hasPrefix("access-control-")
            {
                continue
            }
            outHeaders[lk] = v
        }

        var status = decoded.statusCode
        var body = decoded.body
        let isHead = (method == "HEAD")

        if status == 200,
           let rangeHeader = requestRange,
           rangeHeader.lowercased().hasPrefix("bytes="),
           outHeaders["content-encoding"] == nil,
           !decoded.contentType.lowercased().hasPrefix("text/"),
           !decoded.contentType.lowercased().contains("json"),
           !decoded.contentType.lowercased().contains("mpegurl")
        {
            let total = body.count
            let spec = String(rangeHeader.dropFirst(6)).components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
            let bounds = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if bounds.count == 2, total > 0 {
                var start: Int?
                var end: Int?
                if !bounds[0].isEmpty, let s = Int(bounds[0]) {
                    start = s
                    end = bounds[1].isEmpty ? (total - 1) : Int(bounds[1])
                } else if bounds[0].isEmpty, let suffix = Int(bounds[1]), suffix > 0 {
                    start = max(0, total - suffix)
                    end = total - 1
                }
                if let s = start, let e = end, s >= 0, s < total, e >= s {
                    let clampedEnd = min(e, total - 1)
                    body = body.subdata(in: s..<(clampedEnd + 1))
                    status = 206
                    outHeaders["content-range"] = "bytes \(s)-\(clampedEnd)/\(total)"
                    outHeaders["accept-ranges"] = "bytes"
                } else {
                    status = 416
                    body = Data()
                    outHeaders["content-range"] = "bytes */\(total)"
                }
            }
        }

        if status == 204 || status == 304 {
            body = Data()
        }

        let reason = HTTPURLResponse.localizedString(forStatusCode: status)
        var lines = [
            "HTTP/1.1 \(status) \(reason.isEmpty ? "OK" : reason)",
            "Content-Type: \(decoded.contentType)",
            "Cache-Control: no-store",
            "Content-Length: \(body.count)",
            "Connection: close",
        ]
        for (k, v) in outHeaders.sorted(by: { $0.key < $1.key }) {
            lines.append("\(k): \(v)")
        }
        lines.append("")
        lines.append("")

        var wire = Data(lines.joined(separator: "\r\n").utf8)
        if !isHead && !body.isEmpty {
            wire.append(body)
        }
        connection.send(content: wire, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func sendError(
        connection: NWConnection,
        status: String,
        extraHeaders: [String: String] = [:]
    ) {
        var lines = [
            "HTTP/1.1 \(status)",
            "Cache-Control: no-store",
            "Content-Length: 0",
            "Connection: close",
        ]
        for (k, v) in extraHeaders {
            lines.append("\(k): \(v)")
        }
        lines.append("")
        lines.append("")
        connection.send(content: Data(lines.joined(separator: "\r\n").utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

// MARK: - Native CPython 3.14 Source Host

/// Manages session-pooled native CPython 3.14 TVBox Spider execution on iOS (`MMPythonNativeBridge`)
private final class PythonTransitionRegistrationBox: @unchecked Sendable {
    private let lock = NSLock()
    private weak var coordinator: NetworkPathTransitionCoordinator?
    private var token: UUID?

    func attach(coordinator: NetworkPathTransitionCoordinator, token: UUID) {
        lock.lock()
        self.coordinator = coordinator
        self.token = token
        lock.unlock()
    }

    deinit {
        lock.lock()
        let coord = coordinator
        let tok = token
        coordinator = nil
        token = nil
        lock.unlock()
        if let coord = coord, let tok = tok {
            coord.unregisterTransitionHandler(tok)
        }
    }
}

/// with an embedded loopback HTTP `/proxy` server (`PythonLocalProxyServer`).
public actor PythonSourceHost {
    public static let shared = PythonSourceHost()

    private static let compoundJsonFileNames: [String] = [
        "tokenm.json",
        "token.json",
        "tokentemplate.json",
        "wexfnwconfig.json",
        "config_center.json",
    ]

    private struct SessionQueueWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private struct ResolvedSessionDescriptor {
        let sessionKey: String
        let effectiveSite: CmsSite
        let effectiveExt: String
        let isPrivate: Bool
    }

    private let transport: PythonNativeBridgeTransport
    private let privacyGate: PythonBridgePrivacyGate
    private let proxyServer = PythonLocalProxyServer()
    private let transitionRegistration = PythonTransitionRegistrationBox()
    private var openSessionsByKey: [String: String] = [:]
    private var sessionKeyById: [String: String] = [:]
    private var proxyTokensBySessionId: [String: String] = [:]
    private var sessionAccessOrder: [String] = []
    private var busySessionKeys: Set<String> = []
    private var sessionWaitersByKey: [String: [SessionQueueWaiter]] = [:]
    private var activeCallIdsBySessionId: [String: Set<String>] = [:]
    private var lastSyncedCredentialsFingerprint: String?
    private var lastSyncedSandboxDir: String?
    private var networkResetCount: Int = 0

    public init(
        transport: PythonNativeBridgeTransport? = nil,
        networkCoordinator: NetworkPathTransitionCoordinator = .shared
    ) {
        let gate = PythonBridgePrivacyGate()
        self.privacyGate = gate
        if let custom = transport {
            self.transport = custom
        } else {
            #if canImport(MarcoNativeBridges)
            self.transport = NativeBridgePythonTransport(privacyGate: gate)
            #else
            self.transport = UnavailablePythonTransport()
            #endif
        }
        let regBox = self.transitionRegistration
        let tok = networkCoordinator.registerTransitionHandler { [weak self] _ in
            Task.detached(priority: .userInitiated) { [weak self] in
                await self?.resetNetworkPools()
            }
        }
        regBox.attach(coordinator: networkCoordinator, token: tok)
    }

    public func networkResetCountForTesting() -> Int {
        networkResetCount
    }

    /// Cancels all active in-flight Python spider calls immediately and closes open sessions
    /// so urllib3 / requests / httpx keep-alive pools pinned to dead VPN tunnels are purged.
    public func resetNetworkPools() async {
        networkResetCount += 1
        let activeSnapshot = activeCallIdsBySessionId
        activeCallIdsBySessionId.removeAll()
        for (sid, callIds) in activeSnapshot {
            for cid in callIds {
                transport.cancelCall(sessionId: sid, callId: cid)
            }
        }
        await closeAll()
    }

    public nonisolated var isRuntimeAvailable: Bool {
        transport.isAvailable
    }

    public nonisolated func runtimeStatus() -> PythonRuntimeStatus {
        transport.capabilities()
    }

    public static func virtualLocalConfigResponse(
        for urlString: String,
        isPrivate: Bool = false,
        storage: IOSStorageManager = .shared
    ) -> VirtualLocalConfigPayload? {
        guard !isPrivate, NetdiskCredentialSyncBridge.isVirtualLocalConfigUrl(urlString) else {
            return nil
        }
        return NetdiskCredentialSyncBridge.virtualLocalConfigResponse(for: urlString, storage: storage)
    }

    public static func overlayRemoteConfigData(
        _ data: Data,
        urlString: String,
        isPrivate: Bool = false,
        storage: IOSStorageManager = .shared
    ) -> Data {
        guard !isPrivate, NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(urlString) else {
            return data
        }
        return NetdiskCredentialSyncBridge.overlayRemoteConfigData(
            data,
            urlString: urlString,
            isPrivate: false,
            storage: storage
        )
    }

    public static func sandboxStateDirectory() -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        return caches.appendingPathComponent("MarcoMovieIOS/python-state", isDirectory: true)
    }

    private static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func normalizedDriveOrder(storage: IOSStorageManager) -> [String] {
        let raw = storage.preferences().netdiskDriveOrder
        return raw.isEmpty ? NetdiskProvider.defaultOrder.map(\.rawValue) : raw
    }

    private static func singleDriveTextEntries(
        activeCreds: [String: String],
        order: [String]
    ) -> [(name: String, value: String)] {
        let ali = activeCreds["ali"] ?? ""
        let quark = activeCreds["quark"] ?? ""
        let uc = activeCreds["uc"] ?? ""
        let baidu = activeCreds["baidu"] ?? ""
        let d115 = activeCreds["115"] ?? ""
        let xunlei = activeCreds["xunlei"] ?? ""
        let guangya = activeCreds["guangya"] ?? ""
        let tianyi = activeCreds["tianyi"] ?? ""
        let yidong = activeCreds["yidong"] ?? ""
        let pan123 = activeCreds["pan123"] ?? ""
        let pikpak = activeCreds["pikpak"] ?? ""
        return [
            ("ali_token.txt", ali),
            ("token.txt", ali),
            ("quark_cookie.txt", quark),
            ("uc_cookie.txt", uc),
            ("baidu_cookie.txt", baidu),
            ("115_cookie.txt", d115),
            ("xunlei_cookie.txt", xunlei),
            ("guangya_cookie.txt", guangya),
            ("tianyi_cookie.txt", tianyi),
            ("189_cookie.txt", tianyi),
            ("yidong_cookie.txt", yidong),
            ("139_cookie.txt", yidong),
            ("pan123_cookie.txt", pan123),
            ("123_cookie.txt", pan123),
            ("pikpak_token.txt", pikpak),
            ("pan_order.txt", order.joined(separator: ",")),
        ]
    }

    /// Generates a pure-Python iOS sandbox compatibility shim injected before spider execution.
    /// Redirects Android `/sdcard/TVBox/...`, `/storage/emulated/0/TVBox/...`, and relative `TVBox/...`
    /// filesystem lookups into the app sandbox `python-state/TVBox` directory, and intercepts
    /// `clan://localhost/...` and `http(s)://(127.0.0.1|localhost):9978/file/...` in `requests` and `urllib`.
    public static func buildIosSandboxShimSource(stateDirectory: URL) -> String {
        let escapedDir: String = {
            if let data = try? JSONSerialization.data(withJSONObject: [stateDirectory.path]),
               let arrStr = String(data: data, encoding: .utf8),
               arrStr.count >= 2
            {
                return String(arrStr.dropFirst().dropLast())
            }
            let fallback = stateDirectory.path
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(fallback)\""
        }()
        return """
        # -*- coding: utf-8 -*-
        import builtins
        import email.message
        import io
        import os
        import urllib.parse
        import urllib.request
        import urllib.response

        _DEFAULT_STATE_DIR = \(escapedDir)
        _INSTALLED = False
        _ORIG_OPEN = builtins.open
        _ORIG_EXISTS = os.path.exists
        _ORIG_ISFILE = os.path.isfile
        _ORIG_ISDIR = os.path.isdir
        _ORIG_LISTDIR = os.listdir

        def _get_dirs():
            state_dir = os.environ.get("MARCO_PYTHON_STATE_DIR") or _DEFAULT_STATE_DIR
            tvbox_dir = os.path.join(state_dir, "TVBox")
            return state_dir, tvbox_dir

        def _safe_rel_parts(rel_text):
            cleaned = rel_text.replace("\\\\", "/")
            parts = []
            for seg in cleaned.split("/"):
                if not seg or seg == ".":
                    continue
                if seg == ".." or "\\x00" in seg:
                    return None
                parts.append(seg)
            return parts

        def _redirect_android_path(raw_path, for_write=False):
            if isinstance(raw_path, bytes):
                try:
                    text = os.fsdecode(raw_path)
                    as_bytes = True
                except Exception:
                    return raw_path
            elif isinstance(raw_path, os.PathLike):
                text = os.fsdecode(os.fspath(raw_path))
                as_bytes = False
            elif isinstance(raw_path, str):
                text = raw_path
                as_bytes = False
            else:
                return raw_path

            norm = text.replace("\\\\", "/")
            lower = norm.lower()
            rel = None
            for prefix in (
                "/sdcard/tvbox/",
                "/storage/emulated/0/tvbox/",
                "/mnt/sdcard/tvbox/",
            ):
                if lower.startswith(prefix):
                    rel = norm[len(prefix):]
                    break
            if rel is None:
                for exact in (
                    "/sdcard/tvbox",
                    "/storage/emulated/0/tvbox",
                    "/mnt/sdcard/tvbox",
                ):
                    if lower == exact:
                        rel = ""
                        break
            if rel is None:
                trimmed = norm[2:] if norm.startswith("./") else norm
                trimmed_lower = trimmed.lower()
                if trimmed_lower == "tvbox":
                    rel = ""
                elif trimmed_lower.startswith("tvbox/"):
                    rel = trimmed[len("tvbox/"):]

            if rel is None:
                return raw_path

            parts = _safe_rel_parts(rel)
            if parts is None:
                return raw_path

            state_dir, tvbox_dir = _get_dirs()
            if not parts:
                mapped = tvbox_dir
            else:
                tvbox_cand = os.path.join(tvbox_dir, *parts)
                state_cand = os.path.join(state_dir, *parts)
                if for_write:
                    try:
                        os.makedirs(os.path.dirname(tvbox_cand), exist_ok=True)
                    except Exception:
                        pass
                    mapped = tvbox_cand
                elif _ORIG_EXISTS(tvbox_cand):
                    mapped = tvbox_cand
                elif _ORIG_EXISTS(state_cand):
                    mapped = state_cand
                else:
                    target_lower = parts[-1].lower()
                    found = None
                    for base_dir in (tvbox_dir, state_dir):
                        try:
                            if _ORIG_ISDIR(base_dir):
                                for entry in _ORIG_LISTDIR(base_dir):
                                    if entry.lower() == target_lower:
                                        found = os.path.join(base_dir, entry)
                                        break
                        except Exception:
                            pass
                        if found:
                            break
                    mapped = found or tvbox_cand

            return os.fsencode(mapped) if as_bytes else mapped

        def _extract_virtual_rel(url_str):
            if not isinstance(url_str, str):
                return None
            trimmed = url_str.strip()
            lower = trimmed.lower()
            tail = None
            for prefix in (
                "http://127.0.0.1:9978/file/",
                "https://127.0.0.1:9978/file/",
                "http://localhost:9978/file/",
                "https://localhost:9978/file/",
                "clan://localhost/",
            ):
                if lower.startswith(prefix):
                    tail = trimmed[len(prefix):]
                    break
            if tail is None:
                return None
            for sep in ("?", "#"):
                idx = tail.find(sep)
                if idx >= 0:
                    tail = tail[:idx]
            return urllib.parse.unquote(tail).lstrip("/")

        def _read_virtual_local_file(url_str):
            rel = _extract_virtual_rel(url_str)
            if not rel:
                return None
            parts = _safe_rel_parts(rel)
            if not parts:
                return None
            state_dir, tvbox_dir = _get_dirs()
            candidates = [
                os.path.join(state_dir, *parts),
                os.path.join(tvbox_dir, *parts),
                os.path.join(tvbox_dir, parts[-1]),
                os.path.join(state_dir, parts[-1]),
            ]
            for cand in candidates:
                try:
                    if _ORIG_ISFILE(cand):
                        with _ORIG_OPEN(cand, "rb") as fh:
                            data = fh.read()
                        ctype = "application/json; charset=utf-8" if cand.lower().endswith(".json") else "text/plain; charset=utf-8"
                        return data, ctype
                except Exception:
                    pass
            target_lower = parts[-1].lower()
            for base_dir in (tvbox_dir, state_dir):
                try:
                    if _ORIG_ISDIR(base_dir):
                        for entry in _ORIG_LISTDIR(base_dir):
                            if entry.lower() == target_lower:
                                cand = os.path.join(base_dir, entry)
                                if _ORIG_ISFILE(cand):
                                    with _ORIG_OPEN(cand, "rb") as fh:
                                        data = fh.read()
                                    ctype = "application/json; charset=utf-8" if entry.lower().endswith(".json") else "text/plain; charset=utf-8"
                                    return data, ctype
                except Exception:
                    pass
            return None

        def install():
            global _INSTALLED, _ORIG_OPEN, _ORIG_EXISTS, _ORIG_ISFILE, _ORIG_ISDIR, _ORIG_LISTDIR
            if _INSTALLED:
                return
            _INSTALLED = True

            _ORIG_OPEN = builtins.open
            _orig_io_open = io.open
            _ORIG_EXISTS = os.path.exists
            _ORIG_ISFILE = os.path.isfile
            _ORIG_ISDIR = os.path.isdir
            _ORIG_LISTDIR = os.listdir

            def _ios_open(file, mode="r", *args, **kwargs):
                if isinstance(file, int):
                    return _ORIG_OPEN(file, mode, *args, **kwargs)
                for_write = isinstance(mode, str) and any(c in mode for c in ("w", "a", "x", "+"))
                mapped = _redirect_android_path(file, for_write=for_write)
                return _ORIG_OPEN(mapped, mode, *args, **kwargs)

            def _ios_io_open(file, mode="r", *args, **kwargs):
                if isinstance(file, int):
                    return _orig_io_open(file, mode, *args, **kwargs)
                for_write = isinstance(mode, str) and any(c in mode for c in ("w", "a", "x", "+"))
                mapped = _redirect_android_path(file, for_write=for_write)
                return _orig_io_open(mapped, mode, *args, **kwargs)

            def _ios_exists(path):
                return _ORIG_EXISTS(_redirect_android_path(path, for_write=False))

            def _ios_isfile(path):
                return _ORIG_ISFILE(_redirect_android_path(path, for_write=False))

            def _ios_isdir(path):
                return _ORIG_ISDIR(_redirect_android_path(path, for_write=False))

            def _ios_listdir(path="."):
                return _ORIG_LISTDIR(_redirect_android_path(path, for_write=False))

            builtins.open = _ios_open
            io.open = _ios_io_open
            os.path.exists = _ios_exists
            os.path.isfile = _ios_isfile
            os.path.isdir = _ios_isdir
            os.listdir = _ios_listdir

            try:
                import requests
                import requests.sessions

                _orig_req = requests.Session.request

                def _ios_session_request(self, method, url, *args, **kwargs):
                    if isinstance(url, str):
                        hit = _read_virtual_local_file(url)
                        if hit is not None:
                            data, ctype = hit
                            resp = requests.Response()
                            resp.status_code = 200
                            resp.reason = "OK"
                            resp.url = url
                            resp.encoding = "utf-8"
                            resp._content = b"" if str(method).upper() == "HEAD" else data
                            resp._content_consumed = True
                            resp.headers["Content-Type"] = ctype
                            resp.headers["Content-Length"] = str(len(data))
                            resp.headers["Cache-Control"] = "no-store"
                            return resp
                        rel = _extract_virtual_rel(url)
                        if rel is not None and url.strip().lower().startswith("clan://localhost/"):
                            url = "http://127.0.0.1:9978/file/" + rel
                    return _orig_req(self, method, url, *args, **kwargs)

                requests.Session.request = _ios_session_request
                if requests.sessions.Session is not requests.Session:
                    requests.sessions.Session.request = _ios_session_request
            except Exception:
                pass

            try:
                _orig_urlopen = urllib.request.urlopen

                def _ios_urlopen(url, *args, **kwargs):
                    url_str = url.full_url if isinstance(url, urllib.request.Request) else (url if isinstance(url, str) else "")
                    hit = _read_virtual_local_file(url_str)
                    if hit is not None:
                        data, ctype = hit
                        msg = email.message.Message()
                        msg["Content-Type"] = ctype
                        msg["Content-Length"] = str(len(data))
                        msg["Cache-Control"] = "no-store"
                        return urllib.response.addinfourl(io.BytesIO(data), msg, url_str, code=200)
                    return _orig_urlopen(url, *args, **kwargs)

                urllib.request.urlopen = _ios_urlopen
            except Exception:
                pass
        """
    }

    public func syncNetdiskSandboxFiles(from storage: IOSStorageManager? = nil) {
        let fm = FileManager.default
        guard let stateDir = Self.sandboxStateDirectory() else {
            return
        }
        let tvboxDir = stateDir.appendingPathComponent("TVBox", isDirectory: true)
        let effectiveStorage = storage ?? .shared
        privacyGate.setStorage(effectiveStorage)

        let activeCreds = NetdiskCredentialSyncBridge.activeCredentialMap(storage: effectiveStorage)
        let order = Self.normalizedDriveOrder(storage: effectiveStorage)
        let canonicalCreds = activeCreds.keys.sorted()
            .map { "\($0)=\(activeCreds[$0] ?? "")" }
            .joined(separator: "&")
        let fingerprint = Self.sha256Hex("\(canonicalCreds)|order=\(order.joined(separator: ","))")

        let sentinelStatePath = stateDir.appendingPathComponent("tokenm.json").path
        let sentinelTvboxPath = tvboxDir.appendingPathComponent("tokenm.json").path
        if lastSyncedSandboxDir == stateDir.path && lastSyncedCredentialsFingerprint == fingerprint {
            if !activeCreds.isEmpty {
                if fm.fileExists(atPath: sentinelStatePath) && fm.fileExists(atPath: sentinelTvboxPath) {
                    return
                }
            } else if !fm.fileExists(atPath: sentinelStatePath) && !fm.fileExists(atPath: sentinelTvboxPath) {
                return
            }
        }

        let combinedObj = NetdiskCredentialSyncBridge.buildCombinedConfigObject(storage: effectiveStorage)
        let textEntries = Self.singleDriveTextEntries(activeCreds: activeCreds, order: order)

        let anyExisting = Self.compoundJsonFileNames.contains {
            fm.fileExists(atPath: stateDir.appendingPathComponent($0).path)
                || fm.fileExists(atPath: tvboxDir.appendingPathComponent($0).path)
        } || textEntries.contains {
            fm.fileExists(atPath: stateDir.appendingPathComponent($0.name).path)
                || fm.fileExists(atPath: tvboxDir.appendingPathComponent($0.name).path)
        }
        guard !activeCreds.isEmpty || anyExisting else {
            lastSyncedCredentialsFingerprint = fingerprint
            lastSyncedSandboxDir = stateDir.path
            return
        }

        let targetDirs = [stateDir, tvboxDir]
        for dir in targetDirs {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        if JSONSerialization.isValidJSONObject(combinedObj),
           let data = try? JSONSerialization.data(withJSONObject: combinedObj, options: [.sortedKeys])
        {
            var lineData = data
            lineData.append(0x0A)
            for dir in targetDirs {
                for fileName in Self.compoundJsonFileNames {
                    try? lineData.write(to: dir.appendingPathComponent(fileName), options: [.atomic])
                }
            }
        }

        for entry in textEntries {
            for dir in targetDirs {
                let targetUrl = dir.appendingPathComponent(entry.name)
                if entry.value.isEmpty {
                    if fm.fileExists(atPath: targetUrl.path) {
                        try? fm.removeItem(at: targetUrl)
                    }
                } else {
                    try? Data(entry.value.utf8).write(to: targetUrl, options: [.atomic])
                }
            }
        }

        lastSyncedCredentialsFingerprint = fingerprint
        lastSyncedSandboxDir = stateDir.path
    }

    // MARK: - Per-Session-Key Serialized Execution Queue

    private func computeSessionDescriptor(
        for site: CmsSite,
        scriptSource: String,
        storage: IOSStorageManager
    ) -> ResolvedSessionDescriptor {
        let isPrivate = site.isEffectivelyPrivate
        let effectiveSite = NetdiskCredentialSyncBridge.injectNetdiskCredentials(into: site, storage: storage)
        let effectiveExt: String = {
            if let raw = effectiveSite.rawExtension, !raw.isEmpty {
                return (raw == site.rawExtension && effectiveSite.ext != site.ext) ? effectiveSite.ext : raw
            }
            return effectiveSite.ext
        }()

        let credFingerprint: String = {
            guard !isPrivate else { return "private" }
            let map = NetdiskCredentialSyncBridge.activeCredentialMap(storage: storage)
            guard !map.isEmpty else { return "" }
            return map.keys.sorted().map { "\($0)=\(map[$0] ?? "")" }.joined(separator: "&")
        }()

        let extDigest = Self.sha256Hex(effectiveExt)
        let credDigest = Self.sha256Hex(credFingerprint)
        let scriptDigest = Self.sha256Hex(scriptSource)
        let sessionKey = "\(effectiveSite.subscriptionId)|\(effectiveSite.key)|\(effectiveSite.api)|\(isPrivate ? "1" : "0")|\(extDigest)|\(credDigest)|\(scriptDigest)"
        return ResolvedSessionDescriptor(
            sessionKey: sessionKey,
            effectiveSite: effectiveSite,
            effectiveExt: effectiveExt,
            isPrivate: isPrivate
        )
    }

    private func acquireSessionTurn(for key: String) async throws {
        try Task.checkCancellation()
        if !busySessionKeys.contains(key) {
            busySessionKeys.insert(key)
            return
        }
        let waiterId = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                if !busySessionKeys.contains(key) {
                    busySessionKeys.insert(key)
                    cont.resume(returning: ())
                    return
                }
                sessionWaitersByKey[key, default: []].append(
                    SessionQueueWaiter(id: waiterId, continuation: cont)
                )
            }
        } onCancel: {
            Task {
                await self.cancelSessionWaiter(for: key, waiterId: waiterId)
            }
        }
    }

    private func cancelSessionWaiter(for key: String, waiterId: UUID) {
        guard var list = sessionWaitersByKey[key],
              let idx = list.firstIndex(where: { $0.id == waiterId })
        else {
            return
        }
        let removed = list.remove(at: idx)
        if list.isEmpty {
            sessionWaitersByKey.removeValue(forKey: key)
        } else {
            sessionWaitersByKey[key] = list
        }
        removed.continuation.resume(throwing: CancellationError())
    }

    private func releaseSessionTurn(for key: String) {
        if var list = sessionWaitersByKey[key], !list.isEmpty {
            let next = list.removeFirst()
            if list.isEmpty {
                sessionWaitersByKey.removeValue(forKey: key)
            } else {
                sessionWaitersByKey[key] = list
            }
            next.continuation.resume(returning: ())
            return
        }
        busySessionKeys.remove(key)
    }

    private static func shouldEvictSession(after error: Error) -> Bool {
        if error is CancellationError || Task.isCancelled {
            return true
        }
        if case MarcoError.cancelled = error {
            return true
        }
        let nsError = error as NSError
        if nsError.code == 404 {
            return true
        }
        let lower = error.localizedDescription.lowercased()
        return lower.contains("invalid_handle")
            || lower.contains("invalid handle")
            || lower.contains("python session not found")
            || lower.contains("session not found")
            || lower.contains("python session closed")
            || lower.contains("session closed")
            || lower.contains("404")
            || lower.contains("cancelled")
            || lower.contains("canceled")
    }

    private func evictSession(sessionId: String) async {
        let mappedKey = sessionKeyById.removeValue(forKey: sessionId)
            ?? openSessionsByKey.first(where: { $0.value == sessionId })?.key
        if let key = mappedKey {
            if openSessionsByKey[key] == sessionId {
                openSessionsByKey.removeValue(forKey: key)
            }
            sessionAccessOrder.removeAll { $0 == key }
        }
        if let token = proxyTokensBySessionId.removeValue(forKey: sessionId) {
            proxyServer.unregister(token: token)
        }
        privacyGate.removeSession(sessionId)
        await transport.closeSession(sessionId: sessionId)
    }

    public func ensureSession(
        for site: CmsSite,
        scriptSource: String,
        proxyBaseURL: String? = nil,
        storage: IOSStorageManager = .shared
    ) async throws -> String {
        let desc = computeSessionDescriptor(for: site, scriptSource: scriptSource, storage: storage)
        try await acquireSessionTurn(for: desc.sessionKey)
        defer { releaseSessionTurn(for: desc.sessionKey) }
        try Task.checkCancellation()
        return try await ensureSessionUnlocked(
            descriptor: desc,
            scriptSource: scriptSource,
            proxyBaseURL: proxyBaseURL,
            storage: storage
        )
    }

    private func ensureSessionUnlocked(
        descriptor: ResolvedSessionDescriptor,
        scriptSource: String,
        proxyBaseURL: String?,
        storage: IOSStorageManager
    ) async throws -> String {
        guard transport.isAvailable else {
            throw MarcoError.unsupported("当前轻量模式未嵌入 Python 运行库，请安装完整版 IPA")
        }
        try Task.checkCancellation()
        privacyGate.setStorage(storage)

        let sessionKey = descriptor.sessionKey
        let effectiveSite = descriptor.effectiveSite
        let effectiveExt = descriptor.effectiveExt
        let isPrivate = descriptor.isPrivate

        if let existingId = openSessionsByKey[sessionKey] {
            touchSessionOrder(sessionKey)
            return existingId
        }

        let maxSessions = max(1, transport.capabilities().maxSessions)
        while openSessionsByKey.count >= maxSessions, let oldestKey = sessionAccessOrder.first {
            sessionAccessOrder.removeFirst()
            if let oldId = openSessionsByKey.removeValue(forKey: oldestKey) {
                sessionKeyById.removeValue(forKey: oldId)
                if let oldToken = proxyTokensBySessionId.removeValue(forKey: oldId) {
                    proxyServer.unregister(token: oldToken)
                }
                privacyGate.removeSession(oldId)
                await transport.closeSession(sessionId: oldId)
            }
        }

        let entryName = "spider.py"
        var packageFiles: [String: Data] = [:]
        if isPrivate {
            packageFiles[entryName] = Data(scriptSource.utf8)
        } else {
            syncNetdiskSandboxFiles(from: storage)
            let stateDir = Self.sandboxStateDirectory()
                ?? FileManager.default.temporaryDirectory.appendingPathComponent("MarcoMovieIOS/python-state", isDirectory: true)
            let shimSource = Self.buildIosSandboxShimSource(stateDirectory: stateDir)
            let wrapperEntry = """
            import _marco_ios_sandbox_shim
            _marco_ios_sandbox_shim.install()
            import _marco_spider_impl as _marco_impl
            globals().update({k: v for k, v in _marco_impl.__dict__.items() if not k.startswith("__")})
            """
            packageFiles["_marco_ios_sandbox_shim.py"] = Data(shimSource.utf8)
            packageFiles["_marco_spider_impl.py"] = Data(scriptSource.utf8)
            packageFiles[entryName] = Data(wrapperEntry.utf8)

            var runningBytes = packageFiles.values.reduce(0) { $0 + $1.count }
            let maxPackageBudget = 5 * 1024 * 1024
            func insertPackageFile(_ path: String, data: Data) {
                guard !data.isEmpty,
                      data.count <= 512 * 1024,
                      packageFiles.count < 250,
                      runningBytes + data.count <= maxPackageBudget
                else { return }
                packageFiles[path] = data
                runningBytes += data.count
            }

            let combinedObj = NetdiskCredentialSyncBridge.buildCombinedConfigObject(storage: storage)
            if JSONSerialization.isValidJSONObject(combinedObj),
               let jsonData = try? JSONSerialization.data(withJSONObject: combinedObj, options: [.sortedKeys])
            {
                for fileName in Self.compoundJsonFileNames {
                    insertPackageFile(fileName, data: jsonData)
                    insertPackageFile("TVBox/\(fileName)", data: jsonData)
                }
            }
            let activeCreds = NetdiskCredentialSyncBridge.activeCredentialMap(storage: storage)
            let order = Self.normalizedDriveOrder(storage: storage)
            for entry in Self.singleDriveTextEntries(activeCreds: activeCreds, order: order) where !entry.value.isEmpty {
                let textData = Data(entry.value.utf8)
                insertPackageFile(entry.name, data: textData)
                insertPackageFile("TVBox/\(entry.name)", data: textData)
            }
        }

        let pkg = try PythonPackageDescriptor(
            entryModule: entryName,
            files: packageFiles,
            extensionValue: effectiveExt,
            remoteUrl: effectiveSite.isHttpApi ? effectiveSite.api : nil,
            remoteHeaders: effectiveSite.headers
        )
        let sessionId = UUID().uuidString.lowercased()
        privacyGate.markSession(sessionId, isPrivate: isPrivate)

        let resolvedProxyURL: String?
        var registeredToken: String?
        if let customProxy = proxyBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines), !customProxy.isEmpty {
            resolvedProxyURL = customProxy
        } else {
            let sid = sessionId
            if let reg = try? await proxyServer.register(
                isPrivate: isPrivate,
                storage: storage,
                handler: { [weak self] params in
                    guard let self = self else {
                        throw MarcoError.cancelled
                    }
                    return try await self.invokeProxy(sessionId: sid, params: params)
                }
            ) {
                registeredToken = reg.token
                resolvedProxyURL = reg.proxyBaseURL
            } else {
                resolvedProxyURL = nil
            }
        }

        do {
            if isPrivate { privacyGate.beginPrivateCall() }
            defer { if isPrivate { privacyGate.endPrivateCall() } }
            try await transport.openSession(sessionId: sessionId, package: pkg, proxyBaseURL: resolvedProxyURL)
        } catch {
            if let tok = registeredToken {
                proxyServer.unregister(token: tok)
            }
            privacyGate.removeSession(sessionId)
            throw error
        }

        openSessionsByKey[sessionKey] = sessionId
        sessionKeyById[sessionId] = sessionKey
        if let tok = registeredToken {
            proxyTokensBySessionId[sessionId] = tok
        }
        touchSessionOrder(sessionKey)
        return sessionId
    }

    private func invokeProxy(sessionId: String, params: [String: String]) async throws -> String {
        let queueKey = sessionKeyById[sessionId] ?? "sid|\(sessionId)"
        try await acquireSessionTurn(for: queueKey)
        defer { releaseSessionTurn(for: queueKey) }
        try Task.checkCancellation()
        return try await invokeUnlocked(
            sessionId: sessionId,
            method: "proxy",
            arguments: [params],
            timeoutMs: 18_000
        )
    }

    public func invoke(
        sessionId: String,
        method: String,
        arguments: [Any],
        timeoutMs: Int = 20_000
    ) async throws -> String {
        let queueKey = sessionKeyById[sessionId] ?? "sid|\(sessionId)"
        try await acquireSessionTurn(for: queueKey)
        defer { releaseSessionTurn(for: queueKey) }
        try Task.checkCancellation()
        return try await invokeUnlocked(
            sessionId: sessionId,
            method: method,
            arguments: arguments,
            timeoutMs: timeoutMs
        )
    }

    private func invokeUnlocked(
        sessionId: String,
        method: String,
        arguments: [Any],
        timeoutMs: Int = 20_000
    ) async throws -> String {
        let argData = try JSONSerialization.data(withJSONObject: arguments)
        let argsJson = String(decoding: argData, as: UTF8.self)
        let callId = Self.randomCallId()
        activeCallIdsBySessionId[sessionId, default: []].insert(callId)
        defer {
            if var set = activeCallIdsBySessionId[sessionId] {
                set.remove(callId)
                if set.isEmpty {
                    activeCallIdsBySessionId.removeValue(forKey: sessionId)
                } else {
                    activeCallIdsBySessionId[sessionId] = set
                }
            }
        }
        let isPrivate = privacyGate.isPrivateSession(sessionId)
        if isPrivate { privacyGate.beginPrivateCall() }
        defer { if isPrivate { privacyGate.endPrivateCall() } }
        do {
            return try await transport.callSession(
                sessionId: sessionId,
                callId: callId,
                method: method,
                argumentsJSON: argsJson,
                timeoutMs: min(max(1_000, timeoutMs), 45_000)
            )
        } catch {
            if Self.shouldEvictSession(after: error) {
                await evictSession(sessionId: sessionId)
            }
            throw error
        }
    }

    public func homeContent(site: CmsSite, scriptSource: String) async throws -> SiteHomePayload {
        let desc = computeSessionDescriptor(for: site, scriptSource: scriptSource, storage: .shared)
        try await acquireSessionTurn(for: desc.sessionKey)
        defer { releaseSessionTurn(for: desc.sessionKey) }
        try Task.checkCancellation()

        let sid = try await ensureSessionUnlocked(
            descriptor: desc,
            scriptSource: scriptSource,
            proxyBaseURL: nil,
            storage: .shared
        )
        let rawHome = try await invokeUnlocked(sessionId: sid, method: "home", arguments: [true])
        var categories = CmsParser.parseCategories(rawHome)
        var listing = try CmsParser.parseListing(rawHome)
        if listing.videos.isEmpty {
            try Task.checkCancellation()
            if let rawVod = try? await invokeUnlocked(sessionId: sid, method: "homeVod", arguments: []),
               let vodListing = try? CmsParser.parseListing(rawVod),
               !vodListing.videos.isEmpty
            {
                listing = vodListing
            } else if let firstCat = categories.first {
                try Task.checkCancellation()
                let catSid = try await ensureSessionUnlocked(
                    descriptor: desc,
                    scriptSource: scriptSource,
                    proxyBaseURL: nil,
                    storage: .shared
                )
                if let rawCat = try? await invokeUnlocked(
                    sessionId: catSid,
                    method: "category",
                    arguments: [firstCat.id, "1", true, [:] as [String: String]]
                ),
                   let catListing = try? CmsParser.parseListing(rawCat),
                   !catListing.videos.isEmpty
                {
                    listing = catListing
                }
            }
        }
        if categories.isEmpty && !listing.videos.isEmpty {
            categories = [CmsCategory(id: "all", name: "精选")]
        }
        return SiteHomePayload(categories: categories, listing: listing)
    }

    public func categoryContent(
        site: CmsSite,
        scriptSource: String,
        tid: String,
        page: Int = 1,
        extend: [String: String] = [:]
    ) async throws -> CmsListing {
        let desc = computeSessionDescriptor(for: site, scriptSource: scriptSource, storage: .shared)
        try await acquireSessionTurn(for: desc.sessionKey)
        defer { releaseSessionTurn(for: desc.sessionKey) }
        try Task.checkCancellation()

        let sid = try await ensureSessionUnlocked(
            descriptor: desc,
            scriptSource: scriptSource,
            proxyBaseURL: nil,
            storage: .shared
        )
        let raw = try await invokeUnlocked(
            sessionId: sid,
            method: "category",
            arguments: [tid, "\(max(1, page))", true, extend]
        )
        return try CmsParser.parseListing(raw)
    }

    public func detailContent(site: CmsSite, scriptSource: String, ids: [String]) async throws -> CmsVideo? {
        let desc = computeSessionDescriptor(for: site, scriptSource: scriptSource, storage: .shared)
        try await acquireSessionTurn(for: desc.sessionKey)
        defer { releaseSessionTurn(for: desc.sessionKey) }
        try Task.checkCancellation()

        let sid = try await ensureSessionUnlocked(
            descriptor: desc,
            scriptSource: scriptSource,
            proxyBaseURL: nil,
            storage: .shared
        )
        let raw = try await invokeUnlocked(sessionId: sid, method: "detail", arguments: [ids])
        return try CmsParser.parseListing(raw).videos.first
    }

    public func searchContent(site: CmsSite, scriptSource: String, keyword: String, page: Int = 1) async throws -> [CmsVideo] {
        let desc = computeSessionDescriptor(for: site, scriptSource: scriptSource, storage: .shared)
        try await acquireSessionTurn(for: desc.sessionKey)
        defer { releaseSessionTurn(for: desc.sessionKey) }
        try Task.checkCancellation()

        let sid = try await ensureSessionUnlocked(
            descriptor: desc,
            scriptSource: scriptSource,
            proxyBaseURL: nil,
            storage: .shared
        )
        let raw = try await invokeUnlocked(sessionId: sid, method: "search", arguments: [keyword, false, "\(max(1, page))"])
        return try CmsParser.parseListing(raw).videos
    }

    public func playerContent(
        site: CmsSite,
        scriptSource: String,
        flag: String,
        id: String,
        vipFlags: [String] = []
    ) async throws -> JsResolvedPlayStream {
        let desc = computeSessionDescriptor(for: site, scriptSource: scriptSource, storage: .shared)
        try await acquireSessionTurn(for: desc.sessionKey)
        defer { releaseSessionTurn(for: desc.sessionKey) }
        try Task.checkCancellation()

        let sid = try await ensureSessionUnlocked(
            descriptor: desc,
            scriptSource: scriptSource,
            proxyBaseURL: nil,
            storage: .shared
        )
        let raw = try await invokeUnlocked(sessionId: sid, method: "play", arguments: [flag, id, vipFlags])
        return JsSourceHost.parsePlayerContentResponse(raw, fallbackUrl: id)
    }

    public func liveContent(site: CmsSite, scriptSource: String, url: String) async throws -> String {
        let desc = computeSessionDescriptor(for: site, scriptSource: scriptSource, storage: .shared)
        try await acquireSessionTurn(for: desc.sessionKey)
        defer { releaseSessionTurn(for: desc.sessionKey) }
        try Task.checkCancellation()

        let sid = try await ensureSessionUnlocked(
            descriptor: desc,
            scriptSource: scriptSource,
            proxyBaseURL: nil,
            storage: .shared
        )
        return try await invokeUnlocked(sessionId: sid, method: "liveContent", arguments: [url])
    }

    public func closeAll() async {
        let allIds = Array(openSessionsByKey.values)
        openSessionsByKey.removeAll()
        sessionKeyById.removeAll()
        proxyTokensBySessionId.removeAll()
        sessionAccessOrder.removeAll()
        lastSyncedCredentialsFingerprint = nil
        lastSyncedSandboxDir = nil
        privacyGate.clearSessions()
        proxyServer.stop()
        for sid in allIds {
            await transport.closeSession(sessionId: sid)
        }
    }

    private func touchSessionOrder(_ key: String) {
        if let idx = sessionAccessOrder.firstIndex(of: key) {
            sessionAccessOrder.remove(at: idx)
        }
        sessionAccessOrder.append(key)
    }

    private static func randomCallId() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
