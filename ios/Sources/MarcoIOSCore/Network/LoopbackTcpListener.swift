// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Darwin
import Foundation
import Network

/// Coordinates safe, single-shot closing of a BSD socket file descriptor shared by GCD read/write sources.
private final class BsdFdCloseCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32
    private var activeSources: Int = 0
    private var closingRequested: Bool = false

    init(fd: Int32) {
        self.fd = fd
    }

    deinit {
        let leftover: Int32
        lock.lock()
        leftover = fd
        fd = -1
        lock.unlock()
        if leftover >= 0 {
            _ = Darwin.close(leftover)
        }
    }

    func currentFd() -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        return closingRequested ? -1 : fd
    }

    func registerSource() -> Int32? {
        lock.lock()
        defer { lock.unlock() }
        guard !closingRequested, fd >= 0 else { return nil }
        activeSources += 1
        return fd
    }

    func releaseSource() {
        var fdToClose: Int32 = -1
        lock.lock()
        if activeSources > 0 {
            activeSources -= 1
        }
        if closingRequested && activeSources == 0 && fd >= 0 {
            fdToClose = fd
            fd = -1
        }
        lock.unlock()
        if fdToClose >= 0 {
            _ = Darwin.close(fdToClose)
        }
    }

    func requestClose() {
        var fdToClose: Int32 = -1
        lock.lock()
        closingRequested = true
        if activeSources == 0 && fd >= 0 {
            fdToClose = fd
            fd = -1
        }
        lock.unlock()
        if fdToClose >= 0 {
            _ = Darwin.close(fdToClose)
        }
    }
}

/// Non-blocking POSIX BSD socket connection backed by GCD `DispatchSourceRead` / `DispatchSourceWrite`.
private final class BsdSocketConnection: @unchecked Sendable {
    private struct PendingReceive {
        let minLength: Int
        let maxLength: Int
        var buffer: Data
        let completion: @Sendable (Data?, Bool, Error?) -> Void
    }

    private struct PendingWrite {
        let data: Data
        var offset: Int
        let isComplete: Bool
        let completion: @Sendable (Error?) -> Void
    }

    let peerHost: String?

    private let ioQueue = DispatchQueue(label: "com.pilipala.marcoMovie.ios.loopback-bsd-conn")
    private let stateLock = NSLock()
    private let disconnectOnce = MarcoOnceFlag()
    private let fdCoord: BsdFdCloseCoordinator

    private var callbackQueue: DispatchQueue?
    private var disconnectHandler: (@Sendable () -> Void)?
    private var hasDisconnected: Bool = false

    private var readSource: DispatchSourceRead?
    private var writeSource: DispatchSourceWrite?
    private var pendingReceives: [PendingReceive] = []
    private var pendingWrites: [PendingWrite] = []
    private var isClosedOnIo: Bool = false
    private var readEofReached: Bool = false

    init(fd: Int32, peerHost: String?) {
        self.peerHost = peerHost
        self.fdCoord = BsdFdCloseCoordinator(fd: fd)
        var one: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
    }

    deinit {
        readSource?.cancel()
        readSource = nil
        writeSource?.cancel()
        writeSource = nil
        fdCoord.requestClose()
    }

    func start(queue: DispatchQueue) {
        stateLock.lock()
        callbackQueue = queue
        stateLock.unlock()
    }

    func setDisconnectHandler(_ handler: @escaping @Sendable () -> Void) {
        var shouldFireNow = false
        var targetQueue: DispatchQueue?
        stateLock.lock()
        disconnectHandler = handler
        shouldFireNow = hasDisconnected
        targetQueue = callbackQueue
        stateLock.unlock()

        if shouldFireNow && disconnectOnce.tryClaim() {
            (targetQueue ?? ioQueue).async {
                handler()
            }
        }
    }

    func receive(
        minimumIncompleteLength: Int,
        maximumLength: Int,
        completion: @escaping @Sendable (Data?, Bool, Error?) -> Void
    ) {
        let clampedMax = max(1, min(maximumLength, 1_048_576))
        let clampedMin = max(1, min(minimumIncompleteLength, clampedMax))
        ioQueue.async { [weak self] in
            guard let self = self else {
                completion(nil, true, POSIXError(.ECANCELED))
                return
            }
            if self.isClosedOnIo {
                self.dispatchCallback { completion(nil, true, POSIXError(.ECANCELED)) }
                return
            }
            if self.readEofReached {
                self.dispatchCallback { completion(nil, true, nil) }
                return
            }
            self.pendingReceives.append(
                PendingReceive(
                    minLength: clampedMin,
                    maxLength: clampedMax,
                    buffer: Data(),
                    completion: completion
                )
            )
            self.drainReceivesOnIo()
        }
    }

    func send(
        content: Data?,
        isComplete: Bool,
        completion: @escaping @Sendable (Error?) -> Void
    ) {
        let payload = content ?? Data()
        ioQueue.async { [weak self] in
            guard let self = self else {
                completion(POSIXError(.ECANCELED))
                return
            }
            if self.isClosedOnIo {
                self.dispatchCallback { completion(POSIXError(.ECANCELED)) }
                return
            }
            self.pendingWrites.append(
                PendingWrite(
                    data: payload,
                    offset: 0,
                    isComplete: isComplete,
                    completion: completion
                )
            )
            self.drainWritesOnIo()
        }
    }

    func cancel() {
        notifyDisconnectedIfNeeded()
        ioQueue.async {
            self.closeOnIo(error: POSIXError(.ECANCELED), fireDisconnect: true)
        }
    }

    private func dispatchCallback(_ work: @escaping @Sendable () -> Void) {
        stateLock.lock()
        let queue = callbackQueue ?? ioQueue
        stateLock.unlock()
        queue.async(execute: work)
    }

    private func notifyDisconnectedIfNeeded() {
        var handlerToRun: (@Sendable () -> Void)?
        var targetQueue: DispatchQueue?
        stateLock.lock()
        hasDisconnected = true
        if let h = disconnectHandler, disconnectOnce.tryClaim() {
            handlerToRun = h
            targetQueue = callbackQueue
        }
        stateLock.unlock()
        if let handlerToRun = handlerToRun {
            (targetQueue ?? ioQueue).async {
                handlerToRun()
            }
        }
    }

    private func ensureReadSourceActiveOnIo() {
        guard !isClosedOnIo else { return }
        if readSource != nil { return }
        guard let activeFd = fdCoord.registerSource() else { return }
        let src = DispatchSource.makeReadSource(fileDescriptor: activeFd, queue: ioQueue)
        src.setEventHandler { [weak self] in
            self?.drainReceivesOnIo()
        }
        let coord = fdCoord
        src.setCancelHandler {
            coord.releaseSource()
        }
        readSource = src
        src.resume()
    }

    private func suspendReadSourceIfIdleOnIo() {
        guard let existing = readSource else { return }
        readSource = nil
        existing.cancel()
    }

    private func ensureWriteSourceActiveOnIo() {
        guard !isClosedOnIo else { return }
        if writeSource != nil { return }
        guard let activeFd = fdCoord.registerSource() else { return }
        let src = DispatchSource.makeWriteSource(fileDescriptor: activeFd, queue: ioQueue)
        src.setEventHandler { [weak self] in
            self?.drainWritesOnIo()
        }
        let coord = fdCoord
        src.setCancelHandler {
            coord.releaseSource()
        }
        writeSource = src
        src.resume()
    }

    private func suspendWriteSourceIfIdleOnIo() {
        guard let existing = writeSource else { return }
        writeSource = nil
        existing.cancel()
    }

    private func drainReceivesOnIo() {
        guard !isClosedOnIo else { return }
        let activeFd = fdCoord.currentFd()
        guard activeFd >= 0 else {
            closeOnIo(error: POSIXError(.EBADF), fireDisconnect: true)
            return
        }

        while !pendingReceives.isEmpty {
            var current = pendingReceives[0]
            if readEofReached {
                pendingReceives.removeFirst()
                let dataOut: Data? = current.buffer.isEmpty ? nil : current.buffer
                let cb = current.completion
                dispatchCallback { cb(dataOut, true, nil) }
                continue
            }

            let remainingCap = max(1, current.maxLength - current.buffer.count)
            var scratch = [UInt8](repeating: 0, count: remainingCap)
            var readCount: Int = 0
            var lastErrno: Int32 = 0

            while true {
                readCount = scratch.withUnsafeMutableBytes { rawBuf in
                    guard let base = rawBuf.baseAddress else { return 0 }
                    return Darwin.recv(activeFd, base, remainingCap, 0)
                }
                if readCount < 0 {
                    lastErrno = errno
                    if lastErrno == EINTR {
                        continue
                    }
                }
                break
            }

            if readCount > 0 {
                current.buffer.append(scratch, count: readCount)
                if current.buffer.count >= current.minLength || current.buffer.count >= current.maxLength {
                    pendingReceives.removeFirst()
                    let delivered = current.buffer
                    let cb = current.completion
                    dispatchCallback { cb(delivered, false, nil) }
                    continue
                } else {
                    pendingReceives[0] = current
                    continue
                }
            } else if readCount == 0 {
                readEofReached = true
                pendingReceives.removeFirst()
                let dataOut: Data? = current.buffer.isEmpty ? nil : current.buffer
                let cb = current.completion
                dispatchCallback { cb(dataOut, true, nil) }
                continue
            } else {
                if lastErrno == EAGAIN || lastErrno == EWOULDBLOCK {
                    pendingReceives[0] = current
                    ensureReadSourceActiveOnIo()
                    return
                }
                let posixErr = POSIXError(POSIXErrorCode(rawValue: lastErrno) ?? .EIO)
                pendingReceives.removeFirst()
                let dataOut: Data? = current.buffer.isEmpty ? nil : current.buffer
                let cb = current.completion
                dispatchCallback { cb(dataOut, false, posixErr) }
                failRemainingReceivesOnIo(error: posixErr)
                notifyDisconnectedIfNeeded()
                suspendReadSourceIfIdleOnIo()
                return
            }
        }

        suspendReadSourceIfIdleOnIo()
    }

    private func failRemainingReceivesOnIo(error: Error) {
        let remaining = pendingReceives
        pendingReceives.removeAll()
        for item in remaining {
            let cb = item.completion
            dispatchCallback { cb(nil, false, error) }
        }
    }

    private func drainWritesOnIo() {
        guard !isClosedOnIo else { return }
        let activeFd = fdCoord.currentFd()
        guard activeFd >= 0 else {
            closeOnIo(error: POSIXError(.EBADF), fireDisconnect: true)
            return
        }

        while !pendingWrites.isEmpty {
            var current = pendingWrites[0]
            var blockedOnWrite = false

            while current.offset < current.data.count {
                let remaining = current.data.count - current.offset
                let written: Int = current.data.withUnsafeBytes { rawBuf in
                    guard let base = rawBuf.baseAddress else { return 0 }
                    return Darwin.send(activeFd, base.advanced(by: current.offset), remaining, 0)
                }
                if written > 0 {
                    current.offset += written
                    continue
                }
                let errCode = (written == 0) ? EPIPE : errno
                if errCode == EINTR {
                    continue
                }
                if errCode == EAGAIN || errCode == EWOULDBLOCK {
                    pendingWrites[0] = current
                    blockedOnWrite = true
                    break
                }
                let posixErr = POSIXError(POSIXErrorCode(rawValue: errCode) ?? .EPIPE)
                let remainingWrites = pendingWrites
                pendingWrites.removeAll()
                for item in remainingWrites {
                    let cb = item.completion
                    dispatchCallback { cb(posixErr) }
                }
                notifyDisconnectedIfNeeded()
                suspendWriteSourceIfIdleOnIo()
                return
            }

            if blockedOnWrite {
                ensureWriteSourceActiveOnIo()
                return
            }

            pendingWrites.removeFirst()
            if current.isComplete {
                _ = Darwin.shutdown(activeFd, SHUT_WR)
            }
            let cb = current.completion
            dispatchCallback { cb(nil) }
        }

        suspendWriteSourceIfIdleOnIo()
    }

    private func closeOnIo(error: Error?, fireDisconnect: Bool) {
        if isClosedOnIo { return }
        isClosedOnIo = true

        if let rs = readSource {
            readSource = nil
            rs.cancel()
        }
        if let ws = writeSource {
            writeSource = nil
            ws.cancel()
        }

        fdCoord.requestClose()

        let droppedReceives = pendingReceives
        pendingReceives.removeAll()
        let droppedWrites = pendingWrites
        pendingWrites.removeAll()

        let effectiveErr = error ?? POSIXError(.ECANCELED)
        for r in droppedReceives {
            let cb = r.completion
            dispatchCallback { cb(nil, true, effectiveErr) }
        }
        for w in droppedWrites {
            let cb = w.completion
            dispatchCallback { cb(effectiveErr) }
        }
        if fireDisconnect {
            notifyDisconnectedIfNeeded()
        }
    }
}

/// Unified TCP connection wrapping either Apple `Network.framework` (`NWConnection`)
/// or a non-blocking POSIX BSD socket fd for real-device loopback reliability.
public final class LoopbackTcpConnection: @unchecked Sendable {
    private enum Backend {
        case nw(NWConnection)
        case bsd(BsdSocketConnection)
    }

    private let backend: Backend
    private let lock = NSLock()
    private let disconnectOnce = MarcoOnceFlag()
    private var nwCallbackQueue: DispatchQueue?
    private var nwDisconnectHandler: (@Sendable () -> Void)?
    private var nwDisconnected: Bool = false

    public let peerHost: String?

    internal init(nwConnection: NWConnection) {
        self.backend = .nw(nwConnection)
        self.peerHost = Self.extractPeerHost(from: nwConnection.endpoint)
    }

    internal init(bsdFd: Int32, peerHost: String?) {
        let bsd = BsdSocketConnection(fd: bsdFd, peerHost: peerHost)
        self.backend = .bsd(bsd)
        self.peerHost = peerHost
    }

    public func start(queue: DispatchQueue) {
        switch backend {
        case .nw(let conn):
            lock.lock()
            nwCallbackQueue = queue
            lock.unlock()
            conn.stateUpdateHandler = { [weak self] state in
                switch state {
                case .failed, .cancelled:
                    self?.fireNwDisconnectIfNeeded()
                default:
                    break
                }
            }
            conn.start(queue: queue)
        case .bsd(let bsd):
            bsd.start(queue: queue)
        }
    }

    public func setDisconnectHandler(_ handler: @escaping @Sendable () -> Void) {
        switch backend {
        case .nw:
            var fireNow = false
            var targetQueue: DispatchQueue?
            lock.lock()
            nwDisconnectHandler = handler
            fireNow = nwDisconnected
            targetQueue = nwCallbackQueue
            lock.unlock()
            if fireNow && disconnectOnce.tryClaim() {
                (targetQueue ?? DispatchQueue.global(qos: .utility)).async {
                    handler()
                }
            }
        case .bsd(let bsd):
            bsd.setDisconnectHandler(handler)
        }
    }

    public func receive(
        minimumIncompleteLength: Int,
        maximumLength: Int,
        completion: @escaping @Sendable (Data?, Bool, Error?) -> Void
    ) {
        switch backend {
        case .nw(let conn):
            conn.receive(
                minimumIncompleteLength: minimumIncompleteLength,
                maximumLength: maximumLength
            ) { data, _, isComplete, error in
                completion(data, isComplete, error)
            }
        case .bsd(let bsd):
            bsd.receive(
                minimumIncompleteLength: minimumIncompleteLength,
                maximumLength: maximumLength,
                completion: completion
            )
        }
    }

    public func send(
        content: Data?,
        isComplete: Bool = false,
        completion: @escaping @Sendable (Error?) -> Void
    ) {
        switch backend {
        case .nw(let conn):
            conn.send(
                content: content,
                contentContext: isComplete ? .finalMessage : .defaultMessage,
                isComplete: isComplete,
                completion: .contentProcessed { error in
                    completion(error)
                }
            )
        case .bsd(let bsd):
            bsd.send(content: content, isComplete: isComplete, completion: completion)
        }
    }

    public func cancel() {
        switch backend {
        case .nw(let conn):
            fireNwDisconnectIfNeeded()
            conn.cancel()
        case .bsd(let bsd):
            bsd.cancel()
        }
    }

    private func fireNwDisconnectIfNeeded() {
        var handlerToRun: (@Sendable () -> Void)?
        var targetQueue: DispatchQueue?
        lock.lock()
        nwDisconnected = true
        if let h = nwDisconnectHandler, disconnectOnce.tryClaim() {
            handlerToRun = h
            targetQueue = nwCallbackQueue
        }
        lock.unlock()
        if let handlerToRun = handlerToRun {
            (targetQueue ?? DispatchQueue.global(qos: .utility)).async {
                handlerToRun()
            }
        }
    }

    private static func extractPeerHost(from endpoint: NWEndpoint) -> String? {
        guard case let .hostPort(host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let addr):
            let bytes = [UInt8](addr.rawValue)
            if bytes.count == 4 {
                return "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
            }
            return "\(addr)"
        case .ipv6(let addr):
            let raw = [UInt8](addr.rawValue)
            if raw.count == 16 {
                var in6 = in6_addr()
                withUnsafeMutableBytes(of: &in6) { dst in
                    raw.withUnsafeBytes { src in
                        dst.copyMemory(from: src)
                    }
                }
                var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                if Darwin.inet_ntop(AF_INET6, &in6, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                    return String(cString: buf)
                }
            }
            return "\(addr)"
        case .name(let hostname, _):
            return hostname
        @unknown default:
            return nil
        }
    }
}

/// Thread-safe holder allowing a listener's connection handler to be bound during or after startup.
private final class ListenerConnectionHandlerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (LoopbackTcpConnection) -> Void)?
    private var pending: [LoopbackTcpConnection] = []

    init(_ handler: @escaping @Sendable (LoopbackTcpConnection) -> Void) {
        self.handler = handler
    }

    func setHandler(_ newHandler: @escaping @Sendable (LoopbackTcpConnection) -> Void) {
        let queued: [LoopbackTcpConnection]
        lock.lock()
        handler = newHandler
        queued = pending
        pending.removeAll()
        lock.unlock()
        for conn in queued {
            newHandler(conn)
        }
    }

    func dispatch(_ conn: LoopbackTcpConnection) {
        let active: (@Sendable (LoopbackTcpConnection) -> Void)?
        lock.lock()
        active = handler
        if active == nil {
            pending.append(conn)
        }
        lock.unlock()
        active?(conn)
    }
}

/// Unified loopback/LAN TCP listener avoiding real-device XNU `POSIXErrorCode(22): Invalid argument`
/// triggered when pinning an explicit local loopback endpoint with ephemeral port `.any` on `NWParameters`.
/// Uses `NWListener(using: params, on: .any)` with `acceptLocalOnly` + endpoint loopback verification
/// and automatically falls back to a pure POSIX BSD `AF_INET` socket when `NWListener` fails to bind.
public final class LoopbackTcpListener: @unchecked Sendable {
    public enum TransportMode: String, Sendable {
        case automatic
        case nwListenerOnly
        case posixBsdOnly
    }

    public enum ActiveBackend: String, Sendable {
        case nwListener
        case posixBsd
    }

    private enum Impl {
        case nw(NWListener)
        case bsd(DispatchSourceRead)
    }

    public let port: UInt16
    public let backend: ActiveBackend

    private let impl: Impl
    private let handlerBox: ListenerConnectionHandlerBox
    private let cancelOnce = MarcoOnceFlag()

    private init(
        port: UInt16,
        backend: ActiveBackend,
        impl: Impl,
        handlerBox: ListenerConnectionHandlerBox
    ) {
        self.port = port
        self.backend = backend
        self.impl = impl
        self.handlerBox = handlerBox
    }

    deinit {
        cancel()
    }

    /// Validates whether `host` represents a local loopback address (`127.0.0.1`, `::1`,
    /// `::ffff:127.0.0.1`, `localhost`, including scoped IPv6 like `::1%lo0`).
    public static func isLoopbackHostString(_ host: String?) -> Bool {
        guard var clean = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !clean.isEmpty
        else {
            return false
        }
        if clean.hasPrefix("[") && clean.hasSuffix("]") {
            clean = String(clean.dropFirst().dropLast())
        }
        if let pctIdx = clean.firstIndex(of: "%") {
            clean = String(clean[..<pctIdx])
        }
        if clean == "127.0.0.1"
            || clean == "::1"
            || clean == "::ffff:127.0.0.1"
            || clean == "localhost"
            || clean == "0:0:0:0:0:0:0:1"
            || clean == "::ffff:7f00:1"
            || clean == "::ffff:7f00:0001"
        {
            return true
        }
        return false
    }

    /// Validates whether an `NWEndpoint` peer originates from local loopback.
    public static func isLoopbackEndpoint(_ endpoint: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let addr):
            if addr.isLoopback { return true }
            let bytes = [UInt8](addr.rawValue)
            return bytes.count == 4 && bytes[0] == 127 && bytes[1] == 0 && bytes[2] == 0 && bytes[3] == 1
        case .ipv6(let addr):
            if addr.isLoopback { return true }
            let raw = [UInt8](addr.rawValue)
            guard raw.count == 16 else { return false }
            let isV6Loopback = raw[0..<15].allSatisfy { $0 == 0 } && raw[15] == 1
            if isV6Loopback { return true }
            let isV4MappedLoopback = raw[0..<10].allSatisfy { $0 == 0 }
                && raw[10] == 0xFF && raw[11] == 0xFF
                && raw[12] == 127 && raw[13] == 0 && raw[14] == 0 && raw[15] == 1
            return isV4MappedLoopback
        case .name(let hostname, _):
            return isLoopbackHostString(hostname)
        @unknown default:
            return false
        }
    }

    public static func start(
        queue: DispatchQueue,
        loopbackOnly: Bool = true,
        transportMode: TransportMode = .automatic,
        onConnection: @escaping @Sendable (LoopbackTcpConnection) -> Void
    ) async throws -> LoopbackTcpListener {
        let handlerBox = ListenerConnectionHandlerBox(onConnection)
        if transportMode == .posixBsdOnly {
            return try startPosixBsd(queue: queue, loopbackOnly: loopbackOnly, handlerBox: handlerBox)
        }

        // For loopback-only proxies in `.automatic` mode, bind strictly via POSIX BSD `127.0.0.1:0`
        // first: zero XNU `EINVAL(22)`, zero iOS `SO_NECP_LISTENUUID`/`ECONNRESET(54)`, zero LAN
        // exposure, and zero iOS 14+ Local Network permission prompts, with `NWListener` fallback.
        if loopbackOnly && transportMode == .automatic {
            do {
                return try startPosixBsd(queue: queue, loopbackOnly: true, handlerBox: handlerBox)
            } catch {
                return try await startNwListener(queue: queue, loopbackOnly: true, handlerBox: handlerBox)
            }
        }

        do {
            return try await startNwListener(queue: queue, loopbackOnly: loopbackOnly, handlerBox: handlerBox)
        } catch {
            if error is CancellationError {
                throw error
            }
            if transportMode == .automatic {
                return try startPosixBsd(queue: queue, loopbackOnly: loopbackOnly, handlerBox: handlerBox)
            }
            throw error
        }
    }

    public func setConnectionHandler(_ handler: @escaping @Sendable (LoopbackTcpConnection) -> Void) {
        handlerBox.setHandler(handler)
    }

    public func cancel() {
        guard cancelOnce.tryClaim() else { return }
        switch impl {
        case .nw(let listener):
            listener.cancel()
        case .bsd(let source):
            source.cancel()
        }
    }

    private static func startNwListener(
        queue: DispatchQueue,
        loopbackOnly: Bool,
        handlerBox: ListenerConnectionHandlerBox
    ) async throws -> LoopbackTcpListener {
        try Task.checkCancellation()
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        #if os(macOS)
        // On iOS / iOS Simulator, `acceptLocalOnly = true` configures NECP link-local filtering
        // (`SO_NECP_LISTENUUID`) which rejects/resets `127.0.0.1` loopback connections with
        // `ECONNRESET(54)`. Keep `acceptLocalOnly = true` on macOS only and enforce strict
        // loopback peer verification via `isLoopbackEndpoint(conn.endpoint)` on all platforms.
        if loopbackOnly {
            params.acceptLocalOnly = true
        }
        #endif

        let nwListener = try NWListener(using: params, on: .any)
        nwListener.newConnectionHandler = { conn in
            if loopbackOnly && !Self.isLoopbackEndpoint(conn.endpoint) {
                conn.cancel()
                return
            }
            handlerBox.dispatch(LoopbackTcpConnection(nwConnection: conn))
        }

        let taskCancelledFlag = MarcoOnceFlag()
        let boundPort: UInt16 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let once = MarcoOnceFlag()
                nwListener.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        guard once.tryClaim() else { return }
                        if let p = nwListener.port?.rawValue, p > 0 {
                            continuation.resume(returning: p)
                        } else {
                            nwListener.cancel()
                            continuation.resume(throwing: MarcoError.networkFailure("本地监听端口分配失败"))
                        }
                    case .waiting(let err):
                        guard once.tryClaim() else { return }
                        nwListener.cancel()
                        continuation.resume(throwing: MarcoError.networkFailure("本地监听等待失败：\(err)"))
                    case .failed(let err):
                        guard once.tryClaim() else { return }
                        nwListener.cancel()
                        continuation.resume(throwing: MarcoError.networkFailure("本地监听启动失败：\(err)"))
                    case .cancelled:
                        guard once.tryClaim() else { return }
                        let wasTaskCancelled = !taskCancelledFlag.tryClaim()
                        if wasTaskCancelled {
                            continuation.resume(throwing: CancellationError())
                        } else {
                            continuation.resume(throwing: MarcoError.networkFailure("本地监听已取消"))
                        }
                    default:
                        break
                    }
                }
                if Task.isCancelled {
                    _ = taskCancelledFlag.tryClaim()
                    nwListener.cancel()
                    if once.tryClaim() {
                        continuation.resume(throwing: CancellationError())
                    }
                    return
                }
                queue.asyncAfter(deadline: .now() + 3.0) {
                    guard once.tryClaim() else { return }
                    nwListener.cancel()
                    continuation.resume(throwing: MarcoError.networkFailure("本地监听启动超时"))
                }
                nwListener.start(queue: queue)
            }
        } onCancel: {
            _ = taskCancelledFlag.tryClaim()
            nwListener.cancel()
        }

        return LoopbackTcpListener(
            port: boundPort,
            backend: .nwListener,
            impl: .nw(nwListener),
            handlerBox: handlerBox
        )
    }

    private static func startPosixBsd(
        queue: DispatchQueue,
        loopbackOnly: Bool,
        handlerBox: ListenerConnectionHandlerBox
    ) throws -> LoopbackTcpListener {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw MarcoError.networkFailure("BSD 本地监听 socket 创建失败 (errno=\(errno))")
        }

        var ownershipTransferred = false
        defer {
            if !ownershipTransferred {
                _ = Darwin.close(fd)
            }
        }

        var one: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(
            s_addr: (loopbackOnly ? UInt32(INADDR_LOOPBACK) : UInt32(INADDR_ANY)).bigEndian
        )

        let bindResult: Int32 = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            throw MarcoError.networkFailure("BSD 本地监听绑定失败 (errno=\(errno))")
        }

        guard Darwin.listen(fd, SOMAXCONN) == 0 else {
            throw MarcoError.networkFailure("BSD 本地监听 listen 失败 (errno=\(errno))")
        }

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult: Int32 = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.getsockname(fd, saPtr, &boundLen)
            }
        }
        guard nameResult == 0 else {
            throw MarcoError.networkFailure("BSD 本地监听获取端口失败 (errno=\(errno))")
        }
        let boundPort = UInt16(bigEndian: boundAddr.sin_port)
        guard boundPort > 0 else {
            throw MarcoError.networkFailure("BSD 本地监听端口分配失败")
        }

        let acceptSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        acceptSource.setEventHandler {
            while true {
                var peerAddr = sockaddr_in()
                var peerLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let clientFd: Int32 = withUnsafeMutablePointer(to: &peerAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                        Darwin.accept(fd, saPtr, &peerLen)
                    }
                }
                if clientFd < 0 {
                    let err = errno
                    if err == EINTR {
                        continue
                    }
                    if err == EAGAIN || err == EWOULDBLOCK {
                        break
                    }
                    break
                }

                if loopbackOnly {
                    let peerHostOrder = UInt32(bigEndian: peerAddr.sin_addr.s_addr)
                    if peerHostOrder != UInt32(INADDR_LOOPBACK) {
                        _ = Darwin.close(clientFd)
                        continue
                    }
                }

                var clientOne: Int32 = 1
                _ = Darwin.setsockopt(
                    clientFd,
                    SOL_SOCKET,
                    SO_NOSIGPIPE,
                    &clientOne,
                    socklen_t(MemoryLayout<Int32>.size)
                )
                let cFlags = Darwin.fcntl(clientFd, F_GETFL, 0)
                if cFlags >= 0 {
                    _ = Darwin.fcntl(clientFd, F_SETFL, cFlags | O_NONBLOCK)
                }

                var hostBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                let peerStr: String? = Darwin.inet_ntop(
                    AF_INET,
                    &peerAddr.sin_addr,
                    &hostBuf,
                    socklen_t(INET_ADDRSTRLEN)
                ) != nil ? String(cString: hostBuf) : nil

                let connection = LoopbackTcpConnection(bsdFd: clientFd, peerHost: peerStr)
                handlerBox.dispatch(connection)
            }
        }
        acceptSource.setCancelHandler {
            _ = Darwin.close(fd)
        }
        ownershipTransferred = true
        acceptSource.resume()

        return LoopbackTcpListener(
            port: boundPort,
            backend: .posixBsd,
            impl: .bsd(acceptSource),
            handlerBox: handlerBox
        )
    }
}
