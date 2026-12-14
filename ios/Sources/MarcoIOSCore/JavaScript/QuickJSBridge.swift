// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CoreFoundation
import CQuickJS
import Foundation
#if canImport(os)
import os
#endif

public struct JsHttpResponse: Sendable {
    public var statusCode: Int
    public var headers: [String: String]
    public var body: Data
    public var finalUrl: String

    public init(
        statusCode: Int,
        headers: [String: String] = [:],
        body: Data = Data(),
        finalUrl: String = ""
    ) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
        self.finalUrl = finalUrl
    }
}

public typealias JsHttpTransport = @Sendable (
    _ url: String,
    _ method: String,
    _ headers: [String: String],
    _ body: Data?,
    _ timeoutSeconds: TimeInterval
) throws -> JsHttpResponse

private enum NativeCallbackMagic: Int32 {
    case httpReq = 1
    case storage = 2
    case base64 = 3
    case joinUrl = 4
    case cryptoRandom = 5
    case cryptoHash = 6
    case rsaPkcs1 = 7
    case rsaPubEnc = 8
    case zlibInflate = 9
    case nodeCipher = 10
    case parseUrl = 11
    case readAsset = 12
    case readArtifact = 13
    case sleep = 14
    case encodeStr = 15
    case decodeStr = 16
}

private typealias InternalJsHttpTransport = @Sendable (
    _ url: String,
    _ method: String,
    _ headers: [String: String],
    _ body: Data?,
    _ timeoutSeconds: TimeInterval,
    _ followRedirects: Bool,
    _ opId: UInt64
) throws -> JsHttpResponse

private struct QuickJsSendableBox<Value>: @unchecked Sendable {
    let value: Value
}

private final class QuickJsPendingContinuation: @unchecked Sendable {
    private enum State {
        case unattached
        case cancelledBeforeAttach
        case pending(CheckedContinuation<String, Error>)
        case running(CheckedContinuation<String, Error>)
        case finished
    }

    private let lock = NSLock()
    private var state: State = .unattached

    func attach(_ continuation: CheckedContinuation<String, Error>) -> Bool {
        lock.lock()
        switch state {
        case .unattached:
            state = .pending(continuation)
            lock.unlock()
            return true
        case .cancelledBeforeAttach:
            state = .finished
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return false
        case .pending, .running, .finished:
            lock.unlock()
            return false
        }
    }

    func markRunning() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        switch state {
        case .pending(let cont):
            state = .running(cont)
            return true
        case .unattached, .cancelledBeforeAttach, .running, .finished:
            return false
        }
    }

    func cancelIfNotStarted() {
        lock.lock()
        switch state {
        case .unattached:
            state = .cancelledBeforeAttach
            lock.unlock()
        case .pending(let cont):
            state = .finished
            lock.unlock()
            cont.resume(throwing: CancellationError())
        case .cancelledBeforeAttach, .running, .finished:
            lock.unlock()
        }
    }

    func finish(with result: Result<String, Error>) {
        lock.lock()
        let continuation: CheckedContinuation<String, Error>?
        switch state {
        case .pending(let cont), .running(let cont):
            state = .finished
            continuation = cont
        case .unattached, .cancelledBeforeAttach, .finished:
            state = .finished
            continuation = nil
        }
        lock.unlock()
        continuation?.resume(with: result)
    }
}

private final class QuickJsSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let allowRedirects: Bool
    private let allowUntrustedTls: Bool

    init(allowRedirects: Bool, allowUntrustedTls: Bool) {
        self.allowRedirects = allowRedirects
        self.allowUntrustedTls = allowUntrustedTls
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(allowRedirects ? request : nil)
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleAuthChallenge(challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleAuthChallenge(challenge, completionHandler: completionHandler)
    }

    private func handleAuthChallenge(
        _ challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if allowUntrustedTls,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust,
           ResilientHttpClient.allowsRelaxedTls(forHost: challenge.protectionSpace.host)
        {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

private final class QuickJsStrictSessionPool: @unchecked Sendable {
    private let lock = NSLock()
    private var defaultSession: URLSession
    private var noRedirectSession: URLSession
    private var invalidated = false

    init() {
        self.defaultSession = Self.makeDefaultSession()
        self.noRedirectSession = Self.makeNoRedirectSession()
    }

    private static func makeDefaultSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg)
    }

    private static func makeNoRedirectSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        let delegate = QuickJsSessionDelegate(allowRedirects: false, allowUntrustedTls: false)
        return URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    }

    func session(followRedirects: Bool) -> URLSession? {
        lock.lock()
        defer { lock.unlock() }
        guard !invalidated else { return nil }
        return followRedirects ? defaultSession : noRedirectSession
    }

    var defaultSessionIdentity: ObjectIdentifier {
        lock.lock()
        defer { lock.unlock() }
        return ObjectIdentifier(defaultSession)
    }

    func rotate() {
        lock.lock()
        guard !invalidated else {
            lock.unlock()
            return
        }
        let oldDefault = defaultSession
        let oldNoRedirect = noRedirectSession
        defaultSession = Self.makeDefaultSession()
        noRedirectSession = Self.makeNoRedirectSession()
        lock.unlock()
        oldDefault.marcoCancelTasksAndGracefullyInvalidate()
        oldNoRedirect.marcoCancelTasksAndGracefullyInvalidate()
    }

    func invalidateGracefully() {
        lock.lock()
        guard !invalidated else {
            lock.unlock()
            return
        }
        invalidated = true
        let s1 = defaultSession
        let s2 = noRedirectSession
        lock.unlock()
        s1.marcoCancelTasksAndGracefullyInvalidate()
        s2.marcoCancelTasksAndGracefullyInvalidate()
    }
}

private final class QuickJsRelaxedSessionPool: @unchecked Sendable {
    private let lock = NSLock()
    private var relaxedDefaultSession: URLSession?
    private var relaxedNoRedirectSession: URLSession?
    private var invalidated = false

    func session(followRedirects: Bool, coordinator: QuickJsAbortCoordinator) -> URLSession? {
        lock.lock()
        defer { lock.unlock() }
        guard !invalidated else { return nil }
        if followRedirects {
            if let existing = relaxedDefaultSession { return existing }
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpShouldSetCookies = false
            let created = URLSession(
                configuration: cfg,
                delegate: QuickJsSessionDelegate(allowRedirects: true, allowUntrustedTls: true),
                delegateQueue: nil
            )
            relaxedDefaultSession = created
            coordinator.registerSession(created)
            return created
        } else {
            if let existing = relaxedNoRedirectSession { return existing }
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpShouldSetCookies = false
            let created = URLSession(
                configuration: cfg,
                delegate: QuickJsSessionDelegate(allowRedirects: false, allowUntrustedTls: true),
                delegateQueue: nil
            )
            relaxedNoRedirectSession = created
            coordinator.registerSession(created)
            return created
        }
    }

    func rotate() {
        lock.lock()
        guard !invalidated else {
            lock.unlock()
            return
        }
        let s1 = relaxedDefaultSession
        let s2 = relaxedNoRedirectSession
        relaxedDefaultSession = nil
        relaxedNoRedirectSession = nil
        lock.unlock()
        s1?.marcoCancelTasksAndGracefullyInvalidate()
        s2?.marcoCancelTasksAndGracefullyInvalidate()
    }

    func invalidateAndCancel() {
        lock.lock()
        invalidated = true
        let s1 = relaxedDefaultSession
        let s2 = relaxedNoRedirectSession
        relaxedDefaultSession = nil
        relaxedNoRedirectSession = nil
        lock.unlock()
        s1?.marcoCancelTasksAndGracefullyInvalidate()
        s2?.marcoCancelTasksAndGracefullyInvalidate()
    }
}

private final class QuickJsInterruptState: @unchecked Sendable {
    #if canImport(os)
    private let lockPtr: UnsafeMutablePointer<os_unfair_lock>
    #else
    private let lock = NSLock()
    #endif
    private var deadlineNs: UInt64 = 0
    private var aborted: Bool = false
    private var activeOpId: UInt64 = 0
    private var currentOpCancelled: Bool = false
    private var cancelledOpIds: Set<UInt64> = []

    init() {
        #if canImport(os)
        lockPtr = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        lockPtr.initialize(to: os_unfair_lock())
        #endif
    }

    deinit {
        #if canImport(os)
        lockPtr.deinitialize(count: 1)
        lockPtr.deallocate()
        #endif
    }

    @inline(__always)
    private func lockState() {
        #if canImport(os)
        os_unfair_lock_lock(lockPtr)
        #else
        lock.lock()
        #endif
    }

    @inline(__always)
    private func unlockState() {
        #if canImport(os)
        os_unfair_lock_unlock(lockPtr)
        #else
        lock.unlock()
        #endif
    }

    func setDeadline(_ value: UInt64) {
        lockState()
        deadlineNs = (aborted || currentOpCancelled) ? 1 : value
        unlockState()
    }

    func clearDeadline() {
        lockState()
        if !aborted && !currentOpCancelled {
            deadlineNs = 0
        }
        unlockState()
    }

    func currentDeadline() -> UInt64 {
        lockState()
        let val = deadlineNs
        unlockState()
        return val
    }

    func beginOperation(_ opId: UInt64, deadlineNs: UInt64) -> Bool {
        lockState()
        defer { unlockState() }
        if aborted {
            return false
        }
        if opId != 0 && cancelledOpIds.contains(opId) {
            cancelledOpIds.remove(opId)
            return false
        }
        activeOpId = opId
        currentOpCancelled = false
        self.deadlineNs = deadlineNs
        return true
    }

    func endOperation(_ opId: UInt64) {
        lockState()
        if activeOpId == opId {
            activeOpId = 0
            currentOpCancelled = false
            if !aborted {
                deadlineNs = 0
            }
        }
        if opId != 0 {
            cancelledOpIds.remove(opId)
        }
        unlockState()
    }

    func cancelOperation(_ opId: UInt64) {
        guard opId != 0 else { return }
        lockState()
        if cancelledOpIds.count >= 512 {
            let sorted = cancelledOpIds.sorted()
            for stale in sorted.prefix(sorted.count - 256) {
                cancelledOpIds.remove(stale)
            }
        }
        cancelledOpIds.insert(opId)
        if activeOpId == opId {
            currentOpCancelled = true
            deadlineNs = 1
        }
        unlockState()
    }

    func cancelActiveOperations() {
        lockState()
        if activeOpId != 0 {
            if cancelledOpIds.count >= 512 {
                let sorted = cancelledOpIds.sorted()
                for stale in sorted.prefix(sorted.count - 256) {
                    cancelledOpIds.remove(stale)
                }
            }
            cancelledOpIds.insert(activeOpId)
            currentOpCancelled = true
            deadlineNs = 1
        }
        unlockState()
    }

    func currentActiveOpId() -> UInt64 {
        lockState()
        let val = activeOpId
        unlockState()
        return val
    }

    func isOperationCancelled(_ opId: UInt64) -> Bool {
        lockState()
        let isCancelled: Bool
        if aborted {
            isCancelled = true
        } else if opId == 0 {
            isCancelled = currentOpCancelled
        } else {
            isCancelled = (activeOpId == opId && currentOpCancelled) || cancelledOpIds.contains(opId)
        }
        unlockState()
        return isCancelled
    }

    func isCurrentOperationCancelled() -> Bool {
        lockState()
        let flag = aborted || currentOpCancelled
        unlockState()
        return flag
    }

    func markAborted() {
        lockState()
        aborted = true
        deadlineNs = 1
        unlockState()
    }

    func isAborted() -> Bool {
        lockState()
        let flag = aborted
        unlockState()
        return flag
    }

    func shouldInterrupt() -> Bool {
        lockState()
        let flag = aborted || currentOpCancelled
        let d = deadlineNs
        unlockState()
        if flag { return true }
        if d == 0 { return false }
        return DispatchTime.now().uptimeNanoseconds > d
    }
}

private final class AbortableWaiter: @unchecked Sendable {
    private let sema = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var signaled = false

    var isSignaled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return signaled
    }

    func signalOnce() {
        lock.lock()
        if signaled {
            lock.unlock()
            return
        }
        signaled = true
        lock.unlock()
        sema.signal()
    }

    func wait() {
        sema.wait()
    }

    func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        sema.wait(timeout: timeout)
    }
}

private final class QuickJsAbortCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private var aborted = false
    private var activeTasks: [ObjectIdentifier: (opId: UInt64, task: URLSessionDataTask)] = [:]
    private var activeWaiters: [ObjectIdentifier: (opId: UInt64, waiter: AbortableWaiter)] = [:]
    private var ownedSessions: [URLSession] = []

    func registerSession(_ session: URLSession) {
        lock.lock()
        let alreadyAborted = aborted
        if !alreadyAborted {
            ownedSessions.append(session)
        }
        lock.unlock()
        if alreadyAborted {
            session.marcoCancelTasksAndGracefullyInvalidate()
        }
    }

    func registerTask(_ task: URLSessionDataTask, opId: UInt64 = 0) -> Bool {
        lock.lock()
        if aborted {
            lock.unlock()
            task.cancel()
            return false
        }
        activeTasks[ObjectIdentifier(task)] = (opId: opId, task: task)
        lock.unlock()
        return true
    }

    func unregisterTask(_ task: URLSessionDataTask) {
        lock.lock()
        activeTasks.removeValue(forKey: ObjectIdentifier(task))
        lock.unlock()
    }

    func registerWaiter(_ waiter: AbortableWaiter, opId: UInt64 = 0) -> Bool {
        lock.lock()
        if aborted {
            lock.unlock()
            return false
        }
        activeWaiters[ObjectIdentifier(waiter)] = (opId: opId, waiter: waiter)
        lock.unlock()
        return true
    }

    func unregisterWaiter(_ waiter: AbortableWaiter) {
        lock.lock()
        activeWaiters.removeValue(forKey: ObjectIdentifier(waiter))
        lock.unlock()
    }

    /// Cancels only in-flight HTTP tasks and waiters tagged with `opId`, leaving `ownedSessions`
    /// and unrelated operations intact so the QuickJSBridge stays reusable.
    func cancelOperation(_ opId: UInt64) {
        guard opId != 0 else { return }
        var tasksToCancel: [URLSessionDataTask] = []
        var waitersToWake: [AbortableWaiter] = []

        lock.lock()
        let matchingTaskKeys = activeTasks.compactMap { $0.value.opId == opId ? $0.key : nil }
        for key in matchingTaskKeys {
            if let entry = activeTasks.removeValue(forKey: key) {
                tasksToCancel.append(entry.task)
            }
        }
        let matchingWaiterKeys = activeWaiters.compactMap { $0.value.opId == opId ? $0.key : nil }
        for key in matchingWaiterKeys {
            if let entry = activeWaiters.removeValue(forKey: key) {
                waitersToWake.append(entry.waiter)
            }
        }
        lock.unlock()

        for task in tasksToCancel {
            task.cancel()
        }
        for waiter in waitersToWake {
            waiter.signalOnce()
        }
    }

    /// Cancels all currently in-flight HTTP tasks and wakes all waiters without permanently
    /// poisoning the coordinator so the QuickJS VM can continue handling requests after VPN switch.
    func cancelAllActiveOperations() {
        lock.lock()
        let tasks = activeTasks.values.map(\.task)
        activeTasks.removeAll()
        let waiters = activeWaiters.values.map(\.waiter)
        activeWaiters.removeAll()
        lock.unlock()

        for task in tasks {
            task.cancel()
        }
        for waiter in waiters {
            waiter.signalOnce()
        }
    }

    func abortAll() {
        lock.lock()
        aborted = true
        let tasks = activeTasks.values.map(\.task)
        activeTasks.removeAll()
        let waiters = activeWaiters.values.map(\.waiter)
        activeWaiters.removeAll()
        let sessions = ownedSessions
        ownedSessions.removeAll()
        lock.unlock()

        for task in tasks {
            task.cancel()
        }
        for session in sessions {
            session.marcoCancelTasksAndGracefullyInvalidate()
        }
        for waiter in waiters {
            waiter.signalOnce()
        }
    }
}

private func quickJsInterruptCallback(
    _ rt: OpaquePointer?,
    _ opaque: UnsafeMutableRawPointer?
) -> Int32 {
    guard let opaque = opaque else { return 0 }
    let state = Unmanaged<QuickJsInterruptState>.fromOpaque(opaque).takeUnretainedValue()
    return state.shouldInterrupt() ? 1 : 0
}

private func quickJsNativeClosureCallback(
    _ ctx: OpaquePointer?,
    _ thisVal: JSValue,
    _ argc: Int32,
    _ argv: UnsafeMutablePointer<JSValue>?,
    _ magic: Int32,
    _ opaque: UnsafeMutableRawPointer?
) -> JSValue {
    guard let ctx = ctx, let opaque = opaque else {
        return cquickjs_undefined()
    }
    let bridge = Unmanaged<QuickJSBridge>.fromOpaque(opaque).takeUnretainedValue()
    return bridge.handleNativeCallback(ctx: ctx, argc: argc, argv: argv, magic: magic)
}

private func quickjsModuleNormalize(
    _ ctx: OpaquePointer?,
    _ moduleBaseName: UnsafePointer<CChar>?,
    _ moduleName: UnsafePointer<CChar>?,
    _ opaque: UnsafeMutableRawPointer?
) -> UnsafeMutablePointer<CChar>? {
    guard let ctx = ctx, let moduleName = moduleName else { return nil }
    let rawName = String(cString: moduleName)
    let rawBase = moduleBaseName.map { String(cString: $0) } ?? ""
    let normalized = QuickJSBridge.normalizeModuleSpecifier(rawName, relativeTo: rawBase)
    return normalized.withCString { js_strdup(ctx, $0) }
}

private func quickjsModuleLoader(
    _ ctx: OpaquePointer?,
    _ moduleName: UnsafePointer<CChar>?,
    _ opaque: UnsafeMutableRawPointer?
) -> OpaquePointer? {
    guard let ctx = ctx, let moduleName = moduleName, let opaque = opaque else {
        return nil
    }
    let bridge = Unmanaged<QuickJSBridge>.fromOpaque(opaque).takeUnretainedValue()
    let name = String(cString: moduleName)
    return bridge.loadRegisteredModule(ctx: ctx, name: name)
}

/// Thread-safe, memory-bounded, deadline-enforced Swift wrapper around QuickJS-NG (`CQuickJS`).
public final class QuickJSBridge: @unchecked Sendable {
    public static let maxHttpResponseBytes = 6 * 1024 * 1024
    public static let maxRequestsPerOperation = 32
    public static let maxActiveTimers = 128

    public let isPrivate: Bool

    private static let queueKey = DispatchSpecificKey<UInt8>()
    private let queue = DispatchQueue(label: "com.pilipala.marcoMovie.ios.quickjs")
    private let httpQueue = DispatchQueue(label: "com.pilipala.marcoMovie.ios.quickjs.http", attributes: .concurrent)
    private var runtime: OpaquePointer?
    private var context: OpaquePointer?
    private let interruptState = QuickJsInterruptState()
    private let abortCoordinator = QuickJsAbortCoordinator()
    private let opIdLock = NSLock()
    private var nextOperationId: UInt64 = 1
    private var kvStorage: [String: Any] = [:]
    private let storageFileUrl: URL?
    private let internalHttpTransport: InternalJsHttpTransport
    private var strictSessionPool: QuickJsStrictSessionPool?
    private let relaxedSessionPool = QuickJsRelaxedSessionPool()
    private var moduleRegistry: [String: String] = [:]
    private var originUrlString: String = ""
    private var defaultOriginHeaders: [String: String] = [:]
    private var defaultSiteUserAgent: String = ""
    private var localModules: [String: String] = [:]
    private var assetReader: ((String) -> String?)?
    private var artifactBytes: Data?
    private var operationRequestCount: Int = 0
    private var disposed = false

    public init(
        memoryLimitBytes: Int = 96 * 1024 * 1024,
        maxStackBytes: Int = 2 * 1024 * 1024,
        httpTransport: JsHttpTransport? = nil,
        storageFileUrl: URL? = nil,
        isPrivate: Bool = false
    ) throws {
        self.isPrivate = isPrivate
        self.storageFileUrl = storageFileUrl
        self.queue.setSpecific(key: Self.queueKey, value: 1)

        if let storageFileUrl = storageFileUrl,
           let raw = try? Data(contentsOf: storageFileUrl),
           let parsed = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
        {
            self.kvStorage = parsed
        }

        if let customTransport = httpTransport {
            self.internalHttpTransport = { url, method, headers, body, timeoutSec, _, _ in
                try customTransport(url, method, headers, body, timeoutSec)
            }
        } else {
            let strictPool = QuickJsStrictSessionPool()
            self.strictSessionPool = strictPool

            let isPrivateSite = isPrivate
            let interruptRef = self.interruptState
            let coordinator = self.abortCoordinator
            let relaxedPool = self.relaxedSessionPool
            self.internalHttpTransport = { urlString, method, headers, bodyData, timeoutSec, followRedirects, opId in
                if interruptRef.isAborted() || interruptRef.isOperationCancelled(opId) {
                    throw MarcoError.cancelled
                }
                if !isPrivateSite,
                   let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(for: urlString)
                {
                    return JsHttpResponse(
                        statusCode: 200,
                        headers: ["content-type": virtual.contentType],
                        body: virtual.data,
                        finalUrl: urlString
                    )
                }
                guard let url = URL(string: CmsParser.normalizeUrl(urlString)),
                      let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https"
                else {
                    throw MarcoError.invalidFormat("Invalid HTTP URL in JS req: \(urlString)")
                }
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSec)
                req.httpMethod = method
                for (k, v) in headers {
                    req.setValue(v, forHTTPHeaderField: k)
                }
                if req.value(forHTTPHeaderField: "User-Agent") == nil {
                    req.setValue(CmsClient.defaultSafariUserAgent, forHTTPHeaderField: "User-Agent")
                }
                req.httpBody = bodyData
                let finalReq = req

                func executeAttempt(on activeSession: URLSession) throws -> JsHttpResponse {
                    let waiter = AbortableWaiter()
                    let box = LockedResultBox<JsHttpResponse>()
                    let task = activeSession.dataTask(with: finalReq) { data, resp, err in
                        defer { waiter.signalOnce() }
                        if let err = err {
                            box.store(.failure(err))
                            return
                        }
                        var payload = data ?? Data()
                        if payload.count > QuickJSBridge.maxHttpResponseBytes {
                            box.store(.failure(MarcoError.networkFailure("JS HTTP response exceeds 6 MiB limit")))
                            return
                        }
                        let http = resp as? HTTPURLResponse
                        let statusCode = http?.statusCode ?? 200
                        let finalUrl = http?.url?.absoluteString ?? urlString
                        if !isPrivateSite && (200...299).contains(statusCode) {
                            let overlayTarget = NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(finalUrl)
                                ? finalUrl
                                : urlString
                            if NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(overlayTarget) {
                                payload = NetdiskCredentialSyncBridge.overlayRemoteConfigData(
                                    payload,
                                    urlString: overlayTarget,
                                    isPrivate: false
                                )
                            }
                        }
                        var respHeaders: [String: String] = [:]
                        if let all = http?.allHeaderFields {
                            for (rk, rv) in all {
                                respHeaders[String(describing: rk).lowercased()] = String(describing: rv)
                            }
                        }
                        box.store(
                            .success(
                                JsHttpResponse(
                                    statusCode: statusCode,
                                    headers: respHeaders,
                                    body: payload,
                                    finalUrl: finalUrl
                                )
                            )
                        )
                    }
                    guard coordinator.registerTask(task, opId: opId) else {
                        throw MarcoError.cancelled
                    }
                    guard coordinator.registerWaiter(waiter, opId: opId) else {
                        coordinator.unregisterTask(task)
                        task.cancel()
                        throw MarcoError.cancelled
                    }
                    defer {
                        coordinator.unregisterWaiter(waiter)
                        coordinator.unregisterTask(task)
                    }
                    if interruptRef.isAborted() || interruptRef.isOperationCancelled(opId) {
                        task.cancel()
                        throw MarcoError.cancelled
                    }
                    task.resume()
                    let waitResult = waiter.wait(timeout: .now() + timeoutSec + 0.5)
                    if interruptRef.isAborted() || interruptRef.isOperationCancelled(opId) {
                        task.cancel()
                        throw MarcoError.cancelled
                    }
                    if waitResult == .timedOut {
                        task.cancel()
                        throw MarcoError.networkFailure("JS HTTP request timed out")
                    }
                    return try box.load()
                }

                guard let strictSession = strictPool.session(followRedirects: followRedirects) else {
                    throw MarcoError.cancelled
                }
                do {
                    return try executeAttempt(on: strictSession)
                } catch {
                    if !interruptRef.isAborted(),
                       !interruptRef.isOperationCancelled(opId),
                       ResilientHttpClient.isTlsCertificateError(error),
                       ResilientHttpClient.allowsRelaxedTls(for: url),
                       let relaxedSession = relaxedPool.session(
                           followRedirects: followRedirects,
                           coordinator: coordinator
                       )
                    {
                        return try executeAttempt(on: relaxedSession)
                    }
                    throw error
                }
            }
        }

        try queue.sync {
            guard let rt = JS_NewRuntime() else {
                throw MarcoError.scriptExecutionFailed("Failed to allocate QuickJS runtime")
            }
            JS_SetMemoryLimit(rt, memoryLimitBytes)
            JS_SetMaxStackSize(rt, maxStackBytes)
            let interruptOpaque = Unmanaged.passUnretained(interruptState).toOpaque()
            JS_SetInterruptHandler(rt, quickJsInterruptCallback, interruptOpaque)

            let opaqueSelf = Unmanaged.passUnretained(self).toOpaque()
            JS_SetModuleLoaderFunc(rt, quickjsModuleNormalize, quickjsModuleLoader, opaqueSelf)

            guard let ctx = JS_NewContext(rt) else {
                JS_SetInterruptHandler(rt, nil, nil)
                JS_SetModuleLoaderFunc(rt, nil, nil, nil)
                JS_FreeRuntime(rt)
                throw MarcoError.scriptExecutionFailed("Failed to allocate QuickJS context")
            }
            self.runtime = rt
            self.context = ctx
            try installHostGlobals(ctx: ctx)
        }
    }

    deinit {
        close()
    }

    public var defaultSessionIdentityForTesting: ObjectIdentifier? {
        strictSessionPool?.defaultSessionIdentity
    }

    /// Allocates a monotonically increasing non-zero operation identifier for per-operation cancellation.
    public func allocateOperationId() -> UInt64 {
        opIdLock.lock()
        let id = nextOperationId
        nextOperationId &+= 1
        if nextOperationId == 0 {
            nextOperationId = 1
        }
        opIdLock.unlock()
        return id
    }

    /// Cancels a single queued or active operation by `opId` without poisoning the QuickJS bridge
    /// or invalidating its owned `URLSession`s.
    public func cancelOperation(_ opId: UInt64) {
        guard opId != 0 else { return }
        interruptState.cancelOperation(opId)
        abortCoordinator.cancelOperation(opId)
    }

    /// Cancels currently in-flight operations and rotates strict + relaxed `URLSession` pools
    /// on VPN transitions while keeping the QuickJS runtime alive and immediately reusable.
    public func cancelInFlightOperationsAndRotateSessions() {
        interruptState.cancelActiveOperations()
        abortCoordinator.cancelAllActiveOperations()
        strictSessionPool?.rotate()
        relaxedSessionPool.rotate()
    }

    /// Lock-free immediate abort signal: interrupts JS execution, cancels active URLSession tasks & sessions,
    /// and wakes all waiting `.httpReq` semaphores without acquiring `queue`.
    public func signalImmediateAbort() {
        interruptState.markAborted()
        abortCoordinator.abortAll()
    }

    public func close() {
        signalImmediateAbort()
        let performClose = {
            guard !self.disposed else { return }
            self.disposed = true
            if let rt = self.runtime {
                JS_SetInterruptHandler(rt, nil, nil)
                JS_SetModuleLoaderFunc(rt, nil, nil, nil)
            }
            if let ctx = self.context {
                self.clearAllTimers(ctx: ctx)
                let leftover = JS_GetException(ctx)
                JS_FreeValue(ctx, leftover)
                self.clearHostGlobalCallbacks(ctx: ctx)
            }
            self.assetReader = nil
            self.artifactBytes = nil
            self.moduleRegistry.removeAll()
            self.localModules.removeAll()
            self.strictSessionPool?.invalidateGracefully()
            self.strictSessionPool = nil
            self.relaxedSessionPool.invalidateAndCancel()
            if let rt = self.runtime {
                JS_RunGC(rt)
            }
            if let ctx = self.context {
                JS_FreeContext(ctx)
                self.context = nil
            }
            if let rt = self.runtime {
                JS_FreeRuntime(rt)
                self.runtime = nil
            }
        }
        if DispatchQueue.getSpecific(key: Self.queueKey) != nil {
            performClose()
        } else {
            queue.sync(execute: performClose)
        }
    }

    public func registerModule(name: String, source: String) {
        queue.sync {
            moduleRegistry[name] = source
            let normalized = Self.normalizeModuleSpecifier(name)
            if normalized != name {
                moduleRegistry[normalized] = source
            }
        }
    }

    public func hasRegisteredModule(named name: String) -> Bool {
        queue.sync {
            if moduleRegistry[name] != nil { return true }
            let normalized = Self.normalizeModuleSpecifier(name)
            return moduleRegistry[normalized] != nil
        }
    }

    public func resetOperationRequestGuard() {
        queue.sync {
            operationRequestCount = 0
        }
    }

    public func configureSourceContext(
        origin: String,
        headers: [String: String] = [:],
        localModules: [String: String] = [:],
        userAgent: String = ""
    ) {
        queue.sync {
            self.originUrlString = origin
            self.defaultOriginHeaders = headers
            self.localModules = localModules
            let explicitUa = userAgent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !explicitUa.isEmpty {
                self.defaultSiteUserAgent = explicitUa
            } else {
                let headerUa = headers.first(where: { $0.key.lowercased() == "user-agent" })?.value
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                self.defaultSiteUserAgent = headerUa
            }
        }
    }

    public func configureBootstrapContext(
        artifactBytes: Data,
        assetReader: @escaping (String) -> String?
    ) {
        queue.sync {
            self.artifactBytes = artifactBytes
            self.assetReader = assetReader
        }
    }

    /// Normalizes CatVod/TVBox virtual module aliases (`assets://js/lib/...`, `assets://js-host/...`,
    /// `catvod`, `marco:catvod-crypto`) and resolves relative `./` / `../` paths against `baseName`.
    public static func normalizeModuleSpecifier(
        _ rawModuleName: String,
        relativeTo baseName: String = ""
    ) -> String {
        let trimmed = rawModuleName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        var resolved = trimmed
        if (trimmed.hasPrefix("./") || trimmed.hasPrefix("../")) && !baseName.isEmpty {
            resolved = resolveRelativeModulePath(relative: trimmed, base: baseName)
        }

        if resolved == "catvod" {
            return "catvod"
        }
        if resolved == "marco:catvod-crypto" {
            return "marco:catvod-crypto"
        }

        let lower = resolved.lowercased()
        if lower.hasPrefix("assets://js-host/") {
            let clean = String(resolved.dropFirst("assets://js-host/".count))
                .components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? ""
            let file = (clean.components(separatedBy: "/").last ?? clean).lowercased()
            switch file {
            case "cat-lib.mjs", "cat.js", "cat.mjs", "cat.min.js":
                return "assets://js/lib/cat.js"
            case "crypto-js.js", "crypto-js.min.js", "crypto.js":
                return "marco:catvod-crypto"
            case "lodash-shim.mjs", "lodash.min.js", "lodash.js", "underscore.min.js", "underscore.js":
                return "assets://js/lib/lodash-shim.mjs"
            case "cheerio-bridge.mjs", "cheerio.min.js", "cheerio.js":
                return "assets://js/lib/cheerio-bridge.mjs"
            case "jsonpath.mjs", "jsonpath.min.js", "jsonpath.js", "jsonpath-plus.min.js":
                return "assets://js/lib/jsonpath.mjs"
            case "utils-lib.mjs", "utils.js", "utils.mjs", "util.js", "common.js":
                return "assets://js/lib/utils-lib.mjs"
            case "http-shim.mjs", "http.js", "net.js", "request.js":
                return "assets://js/lib/http-shim.mjs"
            case "uri-shim.mjs", "uri.min.js", "uri.js":
                return "assets://js/lib/uri-shim.mjs"
            case "jinja-shim.mjs", "jinja.js", "jinja2.js", "jinja.min.js":
                return "assets://js/lib/jinja-shim.mjs"
            default:
                return resolved
            }
        }

        if lower.hasPrefix("assets://js/lib/") {
            let clean = String(resolved.dropFirst("assets://js/lib/".count))
                .components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? ""
            let file = (clean.components(separatedBy: "/").last ?? clean).lowercased()
            switch file {
            case "cat.js", "cat.mjs", "cat.min.js", "cat-lib.mjs":
                return "assets://js/lib/cat.js"
            case "crypto-js.js", "crypto-js.min.js", "crypto.js":
                return "marco:catvod-crypto"
            case "lodash.min.js", "lodash.js", "lodash-shim.mjs", "underscore.min.js", "underscore.js":
                return "assets://js/lib/lodash-shim.mjs"
            case "cheerio.min.js", "cheerio.js", "cheerio-bridge.mjs":
                return "assets://js/lib/cheerio-bridge.mjs"
            case "jsonpath.min.js", "jsonpath.js", "jsonpath-plus.min.js", "jsonpath.mjs":
                return "assets://js/lib/jsonpath.mjs"
            case "utils.js", "utils.mjs", "util.js", "common.js", "utils-lib.mjs":
                return "assets://js/lib/utils-lib.mjs"
            case "http.js", "net.js", "request.js", "http-shim.mjs":
                return "assets://js/lib/http-shim.mjs"
            case "uri.min.js", "uri.js", "uri-shim.mjs":
                return "assets://js/lib/uri-shim.mjs"
            case "jinja.js", "jinja2.js", "jinja.min.js", "jinja-shim.mjs":
                return "assets://js/lib/jinja-shim.mjs"
            default:
                return resolved
            }
        }

        return resolved
    }

    private static func resolveRelativeModulePath(relative: String, base: String) -> String {
        if let schemeRange = base.range(of: "://") {
            let schemePrefix = String(base[..<schemeRange.upperBound])
            let afterScheme = String(base[schemeRange.upperBound...])
            let noQuery = afterScheme.components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? afterScheme
            let authority: String
            let basePath: String
            if let slashIdx = noQuery.firstIndex(of: "/") {
                authority = String(noQuery[..<slashIdx])
                basePath = String(noQuery[slashIdx...])
            } else {
                authority = noQuery
                basePath = "/"
            }
            let baseDir: String
            if let lastSlash = basePath.lastIndex(of: "/") {
                baseDir = String(basePath[...lastSlash])
            } else {
                baseDir = "/"
            }
            let relQuerySplit = relative.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            let relPath = String(relQuerySplit[0])
            let relSuffix = relQuerySplit.count > 1 ? "?\(relQuerySplit[1])" : ""
            let normalizedPath = normalizePosixPath(baseDir + relPath, leadingSlash: true)
            return "\(schemePrefix)\(authority)\(normalizedPath)\(relSuffix)"
        }

        let baseDir: String
        if let lastSlash = base.lastIndex(of: "/") {
            baseDir = String(base[...lastSlash])
        } else {
            baseDir = ""
        }
        return normalizePosixPath(baseDir + relative, leadingSlash: base.hasPrefix("/"))
    }

    private static func normalizePosixPath(_ raw: String, leadingSlash: Bool) -> String {
        var stack: [String] = []
        for part in raw.split(separator: "/", omittingEmptySubsequences: true) {
            let seg = String(part)
            if seg == "." { continue }
            if seg == ".." {
                if !stack.isEmpty { stack.removeLast() }
                continue
            }
            stack.append(seg)
        }
        let joined = stack.joined(separator: "/")
        return leadingSlash ? "/\(joined)" : joined
    }

    private static func stripShebang(_ source: String) -> String {
        guard source.hasPrefix("#!") else { return source }
        if let nl = source.firstIndex(of: "\n") {
            return String(source[source.index(after: nl)...])
        }
        return ""
    }

    public func evaluate(
        _ script: String,
        filename: String = "<eval>",
        asModule: Bool = false,
        timeoutSeconds: TimeInterval = 8.0
    ) throws -> String {
        try queue.sync {
            try runOperationSync(timeoutSeconds: timeoutSeconds) { rt, ctx in
                try executeEvaluateOnQueue(rt: rt, ctx: ctx, script: script, filename: filename, asModule: asModule)
            }
        }
    }

    /// Non-blocking async variant of `evaluate(_:filename:asModule:timeoutSeconds:)` that dispatches
    /// onto `self.queue` without blocking Swift's cooperative pool and supports per-operation cancellation.
    public func evaluateAsync(
        _ script: String,
        filename: String = "<eval>",
        asModule: Bool = false,
        timeoutSeconds: TimeInterval = 8.0
    ) async throws -> String {
        try await runOperationAsync(timeoutSeconds: timeoutSeconds) { [self] rt, ctx in
            try self.executeEvaluateOnQueue(rt: rt, ctx: ctx, script: script, filename: filename, asModule: asModule)
        }
    }

    /// Compiles and evaluates an ES module, drains its microtask queue and bounded timers,
    /// exposes the evaluated module namespace object on `globalThis.__marcoLastModuleNamespace`,
    /// and returns `"ok"`.
    public func evaluateModule(
        _ source: String,
        filename: String,
        timeoutSeconds: TimeInterval = 10.0
    ) throws -> String {
        try queue.sync {
            try runOperationSync(timeoutSeconds: timeoutSeconds) { rt, ctx in
                try executeEvaluateModuleOnQueue(rt: rt, ctx: ctx, source: source, filename: filename)
            }
        }
    }

    /// Non-blocking async variant of `evaluateModule(_:filename:timeoutSeconds:)` with per-operation cancellation.
    public func evaluateModuleAsync(
        _ source: String,
        filename: String,
        timeoutSeconds: TimeInterval = 10.0
    ) async throws -> String {
        try await runOperationAsync(timeoutSeconds: timeoutSeconds) { [self] rt, ctx in
            try self.executeEvaluateModuleOnQueue(rt: rt, ctx: ctx, source: source, filename: filename)
        }
    }

    public func callGlobalFunction(
        _ name: String,
        arguments: [Any] = [],
        timeoutSeconds: TimeInterval = 10.0
    ) throws -> String {
        try queue.sync {
            try runOperationSync(timeoutSeconds: timeoutSeconds) { rt, ctx in
                try executeCallGlobalFunctionOnQueue(rt: rt, ctx: ctx, name: name, arguments: arguments)
            }
        }
    }

    /// Non-blocking async variant of `callGlobalFunction(_:arguments:timeoutSeconds:)` with per-operation cancellation.
    public func callGlobalFunctionAsync(
        _ name: String,
        arguments: [Any] = [],
        timeoutSeconds: TimeInterval = 10.0
    ) async throws -> String {
        let argsBox = QuickJsSendableBox(value: arguments)
        return try await runOperationAsync(timeoutSeconds: timeoutSeconds) { [self] rt, ctx in
            try self.executeCallGlobalFunctionOnQueue(rt: rt, ctx: ctx, name: name, arguments: argsBox.value)
        }
    }

    private func runOperationSync(
        timeoutSeconds: TimeInterval,
        body: (_ rt: OpaquePointer, _ ctx: OpaquePointer) throws -> String
    ) throws -> String {
        guard !disposed, !interruptState.isAborted(), let rt = runtime, let ctx = context else {
            throw MarcoError.scriptExecutionFailed("QuickJS runtime already closed")
        }
        let budgetNs = UInt64(max(0.05, timeoutSeconds) * 1_000_000_000)
        let deadlineNs = DispatchTime.now().uptimeNanoseconds &+ budgetNs
        guard interruptState.beginOperation(0, deadlineNs: deadlineNs) else {
            throw MarcoError.scriptExecutionFailed("QuickJS runtime already closed")
        }
        JS_UpdateStackTop(rt)
        operationRequestCount = 0
        defer {
            interruptState.endOperation(0)
            if !disposed {
                JS_SetInterruptHandler(rt, nil, nil)
                clearAllTimers(ctx: ctx)
                let leftover = JS_GetException(ctx)
                JS_FreeValue(ctx, leftover)
                if !disposed && !interruptState.isAborted() {
                    let interruptOpaque = Unmanaged.passUnretained(interruptState).toOpaque()
                    JS_SetInterruptHandler(rt, quickJsInterruptCallback, interruptOpaque)
                }
            }
        }
        return try body(rt, ctx)
    }

    private func runOperationAsync(
        timeoutSeconds: TimeInterval,
        body: @escaping @Sendable (_ rt: OpaquePointer, _ ctx: OpaquePointer) throws -> String
    ) async throws -> String {
        try Task.checkCancellation()
        let opId = allocateOperationId()
        let pending = QuickJsPendingContinuation()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard pending.attach(continuation) else {
                    self.interruptState.endOperation(opId)
                    return
                }
                if Task.isCancelled {
                    self.cancelOperation(opId)
                    pending.cancelIfNotStarted()
                    self.interruptState.endOperation(opId)
                    return
                }
                self.queue.async { [self] in
                    guard pending.markRunning() else {
                        self.interruptState.endOperation(opId)
                        return
                    }
                    guard !self.disposed, !self.interruptState.isAborted(),
                          let rt = self.runtime, let ctx = self.context
                    else {
                        self.interruptState.endOperation(opId)
                        pending.finish(with: .failure(MarcoError.scriptExecutionFailed("QuickJS runtime already closed")))
                        return
                    }
                    let budgetNs = UInt64(max(0.05, timeoutSeconds) * 1_000_000_000)
                    let deadlineNs = DispatchTime.now().uptimeNanoseconds &+ budgetNs
                    guard self.interruptState.beginOperation(opId, deadlineNs: deadlineNs) else {
                        self.interruptState.endOperation(opId)
                        pending.finish(with: .failure(CancellationError()))
                        return
                    }
                    JS_UpdateStackTop(rt)
                    self.operationRequestCount = 0
                    let result: Result<String, Error>
                    do {
                        let output = try body(rt, ctx)
                        if self.interruptState.isOperationCancelled(opId) {
                            result = .failure(self.interruptState.isAborted() ? MarcoError.cancelled : CancellationError())
                        } else {
                            result = .success(output)
                        }
                    } catch {
                        if self.interruptState.isOperationCancelled(opId) {
                            result = .failure(self.interruptState.isAborted() ? MarcoError.cancelled : CancellationError())
                        } else {
                            result = .failure(error)
                        }
                    }
                    self.interruptState.endOperation(opId)
                    if !self.disposed {
                        JS_SetInterruptHandler(rt, nil, nil)
                        self.clearAllTimers(ctx: ctx)
                        let leftover = JS_GetException(ctx)
                        JS_FreeValue(ctx, leftover)
                        if !self.disposed && !self.interruptState.isAborted() {
                            let interruptOpaque = Unmanaged.passUnretained(self.interruptState).toOpaque()
                            JS_SetInterruptHandler(rt, quickJsInterruptCallback, interruptOpaque)
                        }
                    }
                    pending.finish(with: result)
                }
            }
        } onCancel: { [weak self] in
            self?.cancelOperation(opId)
            pending.cancelIfNotStarted()
        }
    }

    private func executeEvaluateOnQueue(
        rt: OpaquePointer,
        ctx: OpaquePointer,
        script: String,
        filename: String,
        asModule: Bool
    ) throws -> String {
        let cleanScript = asModule ? Self.stripShebang(script) : script
        let flags = asModule ? Int32(JS_EVAL_TYPE_MODULE) : Int32(JS_EVAL_TYPE_GLOBAL)
        let cChars = cleanScript.utf8CString
        let byteCount = max(0, cChars.count - 1)

        let rawVal: JSValue = cChars.withUnsafeBufferPointer { codePtr in
            filename.withCString { filePtr in
                JS_Eval(ctx, codePtr.baseAddress, byteCount, filePtr, flags)
            }
        }

        return try resolveAndStringifyValue(ctx: ctx, rt: rt, value: rawVal)
    }

    private func executeEvaluateModuleOnQueue(
        rt: OpaquePointer,
        ctx: OpaquePointer,
        source: String,
        filename: String
    ) throws -> String {
        let cleanSource = Self.stripShebang(source)
        let cChars = cleanSource.utf8CString
        let byteCount = max(0, cChars.count - 1)
        let compileFlags = Int32(JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY)

        let compiled: JSValue = cChars.withUnsafeBufferPointer { codePtr in
            filename.withCString { filePtr in
                JS_Eval(ctx, codePtr.baseAddress, byteCount, filePtr, compileFlags)
            }
        }
        if JS_IsException(compiled) {
            let msg = extractExceptionMessage(ctx: ctx)
            if interruptState.isCurrentOperationCancelled() {
                throw interruptState.isAborted() ? MarcoError.cancelled : CancellationError()
            }
            throw MarcoError.scriptExecutionFailed(msg)
        }
        guard JS_IsModule(compiled), let rawModPtr = compiled.u.ptr else {
            JS_FreeValue(ctx, compiled)
            throw MarcoError.scriptExecutionFailed("Failed to compile ES module: \(filename)")
        }
        let modDef = OpaquePointer(rawModPtr)

        // JS_EvalFunction consumes `compiled` and returns the module evaluation promise.
        let evalRet = JS_EvalFunction(ctx, compiled)
        _ = try resolveAndStringifyValue(ctx: ctx, rt: rt, value: evalRet)

        let nsVal = JS_GetModuleNamespace(ctx, modDef)
        if JS_IsException(nsVal) {
            throw MarcoError.scriptExecutionFailed(extractExceptionMessage(ctx: ctx))
        }

        let global = JS_GetGlobalObject(ctx)
        defer { JS_FreeValue(ctx, global) }
        let setRc = "__marcoLastModuleNamespace".withCString { keyPtr in
            JS_SetPropertyStr(ctx, global, keyPtr, nsVal)
        }
        if setRc < 0 {
            throw MarcoError.scriptExecutionFailed(extractExceptionMessage(ctx: ctx))
        }
        return "ok"
    }

    private func executeCallGlobalFunctionOnQueue(
        rt: OpaquePointer,
        ctx: OpaquePointer,
        name: String,
        arguments: [Any]
    ) throws -> String {
        let global = JS_GetGlobalObject(ctx)
        defer { JS_FreeValue(ctx, global) }

        let fnVal = name.withCString { JS_GetPropertyStr(ctx, global, $0) }
        defer { JS_FreeValue(ctx, fnVal) }

        guard JS_IsFunction(ctx, fnVal) else {
            throw MarcoError.scriptExecutionFailed("JS function '\(name)' is not defined")
        }

        var jsArgs: [JSValue] = []
        jsArgs.reserveCapacity(arguments.count)
        defer {
            for arg in jsArgs {
                JS_FreeValue(ctx, arg)
            }
        }

        for arg in arguments {
            jsArgs.append(makeJsValue(ctx: ctx, from: arg))
        }

        let retVal: JSValue = jsArgs.withUnsafeMutableBufferPointer { buf in
            JS_Call(ctx, fnVal, global, Int32(buf.count), buf.baseAddress)
        }
        return try resolveAndStringifyValue(ctx: ctx, rt: rt, value: retVal)
    }

    fileprivate func loadRegisteredModule(ctx: OpaquePointer, name: String) -> OpaquePointer? {
        let normalized = Self.normalizeModuleSpecifier(name)
        let candidateKeys = [
            name,
            normalized,
            "\(name).js",
            "\(name).mjs",
            "\(normalized).js",
            "\(normalized).mjs",
        ]
        var source: String?
        for key in candidateKeys {
            if let found = moduleRegistry[key] ?? localModules[key] {
                source = found
                break
            }
        }
        guard let rawSource = source else {
            _ = cquickjs_throw_plain_error(ctx, "Script dependency not found: \(name)")
            return nil
        }

        let cleanSource = Self.stripShebang(rawSource)
        let cChars = cleanSource.utf8CString
        let byteCount = max(0, cChars.count - 1)
        let compileFlags = Int32(JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY)

        let funcVal: JSValue = cChars.withUnsafeBufferPointer { codePtr in
            name.withCString { namePtr in
                JS_Eval(ctx, codePtr.baseAddress, byteCount, namePtr, compileFlags)
            }
        }
        if JS_IsException(funcVal) {
            return nil
        }
        guard JS_IsModule(funcVal), let rawPtr = funcVal.u.ptr else {
            JS_FreeValue(ctx, funcVal)
            _ = cquickjs_throw_plain_error(ctx, "Compiled module invalid: \(name)")
            return nil
        }
        let modDef = OpaquePointer(rawPtr)
        // QuickJS retains `modDef` inside `ctx->loaded_modules`; release the extra JSValue ref.
        JS_FreeValue(ctx, funcVal)
        return modDef
    }

    // MARK: - Internal Host Setup & Callback Dispatch

    private func installHostGlobals(ctx: OpaquePointer) throws {
        let global = JS_GetGlobalObject(ctx)
        defer { JS_FreeValue(ctx, global) }

        let opaqueSelf = Unmanaged.passUnretained(self).toOpaque()
        func bindClosure(_ jsName: String, argc: Int32, magic: NativeCallbackMagic) {
            let fn = jsName.withCString { namePtr in
                JS_NewCClosure(ctx, quickJsNativeClosureCallback, namePtr, nil, argc, magic.rawValue, opaqueSelf)
            }
            _ = jsName.withCString { namePtr in
                JS_SetPropertyStr(ctx, global, namePtr, fn)
            }
        }

        bindClosure("marco_http_req", argc: 3, magic: .httpReq)
        bindClosure("__hostRequest", argc: 3, magic: .httpReq)
        bindClosure("__hostStorage", argc: 4, magic: .storage)
        bindClosure("__hostBase64", argc: 2, magic: .base64)
        bindClosure("__hostJoin", argc: 2, magic: .joinUrl)
        bindClosure("__hostRandom", argc: 1, magic: .cryptoRandom)
        bindClosure("__hostHash", argc: 2, magic: .cryptoHash)
        bindClosure("__hostRsaPkcs1", argc: 3, magic: .rsaPkcs1)
        bindClosure("__hostRsaPubEnc", argc: 2, magic: .rsaPubEnc)
        bindClosure("__hostZlib", argc: 3, magic: .zlibInflate)
        bindClosure("__hostCipher", argc: 6, magic: .nodeCipher)
        bindClosure("__hostParseUrl", argc: 2, magic: .parseUrl)
        bindClosure("__hostReadAsset", argc: 1, magic: .readAsset)
        bindClosure("__hostReadArtifact", argc: 0, magic: .readArtifact)
        bindClosure("__hostSleep", argc: 1, magic: .sleep)
        bindClosure("__hostEncode", argc: 2, magic: .encodeStr)
        bindClosure("__hostDecode", argc: 2, magic: .decodeStr)

        let bootstrapJs = #"""
        globalThis.global = globalThis;
        globalThis.window = globalThis;
        globalThis.self = globalThis;
        globalThis.navigator = { appName: "Netscape" };
        globalThis.__proxyAddress = "http://127.0.0.1:0/proxy";
        globalThis.sleep = function(ms) { return __hostSleep(Number(ms || 0)); };
        globalThis.encodeStr = function(s, encoding) { return __hostEncode(String(s == null ? "" : s), String(encoding || "UTF-8")); };
        globalThis.decodeStr = function(s, encoding) { return __hostDecode(String(s == null ? "" : s), String(encoding || "UTF-8")); };
        (function() {
            var MAX_TIMERS = 128;
            var seq = 0;
            var timers = Object.create(null);
            var count = 0;
            globalThis.__marcoInstallBoundedTimers = function() {
                globalThis.setTimeout = function(fn, delay) {
                    if (typeof fn !== "function") {
                        throw new TypeError("setTimeout requires a function callback");
                    }
                    if (count >= MAX_TIMERS) {
                        throw new Error("Too many active timers (max 128)");
                    }
                    var id = ++seq;
                    var ms = Number(delay);
                    if (!Number.isFinite(ms) || ms < 0) ms = 0;
                    if (ms > 5000) ms = 5000;
                    var args = [];
                    for (var i = 2; i < arguments.length; i++) args.push(arguments[i]);
                    timers[id] = { id: id, fn: fn, args: args, due: Date.now() + ms };
                    count++;
                    return id;
                };
                globalThis.clearTimeout = function(id) {
                    var key = Number(id);
                    if (Object.prototype.hasOwnProperty.call(timers, key)) {
                        delete timers[key];
                        count = Math.max(0, count - 1);
                    }
                };
            };
            globalThis.__marcoNextTimerDelayMs = function() {
                var keys = Object.keys(timers);
                if (!keys.length) return -1;
                var earliest = Infinity;
                for (var i = 0; i < keys.length; i++) {
                    var t = timers[keys[i]];
                    if (t && t.due < earliest) earliest = t.due;
                }
                if (!Number.isFinite(earliest)) return -1;
                var delta = earliest - Date.now();
                return delta > 0 ? Math.ceil(delta) : 0;
            };
            globalThis.__marcoFireDueTimers = function() {
                var now = Date.now();
                var keys = Object.keys(timers);
                var dueList = [];
                for (var i = 0; i < keys.length; i++) {
                    var t = timers[keys[i]];
                    if (t && t.due <= now) dueList.push(t);
                }
                if (!dueList.length) return 0;
                dueList.sort(function(a, b) { return a.due - b.due || a.id - b.id; });
                var fired = 0;
                for (var j = 0; j < dueList.length; j++) {
                    var item = dueList[j];
                    if (!Object.prototype.hasOwnProperty.call(timers, item.id)) continue;
                    delete timers[item.id];
                    count = Math.max(0, count - 1);
                    fired++;
                    item.fn.apply(globalThis, item.args);
                }
                return fired;
            };
            globalThis.__marcoClearAllTimers = function() {
                timers = Object.create(null);
                count = 0;
            };
            globalThis.__marcoInstallBoundedTimers();
        })();
        globalThis.process = {
            env: {},
            versions: { node: "20.0.0" },
            nextTick: function(fn) { Promise.resolve().then(fn); }
        };
        globalThis.console = {
            log: function() {},
            info: function() {},
            warn: function() {},
            error: function() {},
            debug: function() {}
        };
        globalThis.log = globalThis.console.log;
        globalThis.print = globalThis.console.log;
        globalThis.unsupportedFeature = function(code) {
            globalThis.__drpyUnsupported = String(code || "drpy_source_failed");
            throw new Error(globalThis.__drpyUnsupported);
        };
        function __bridgeJson(raw) {
            var parsed = JSON.parse(raw);
            if (parsed && parsed.error) throw new Error(parsed.error);
            return parsed ? parsed.value : null;
        }
        globalThis.req = function(url, options) {
            var enc = (typeof rule === "object" && rule) ? (rule.encoding || rule["编码"] || "") : "";
            var raw = __hostRequest(String(url || ""), JSON.stringify(options || {}), typeof enc === "string" ? enc : "");
            return JSON.parse(raw);
        };
        globalThis.local = {
            get: function(space, key) {
                var raw = __hostStorage("get", String(space || ""), String(key || ""), "");
                return raw;
            },
            set: function(space, key, val) {
                var encoded = (typeof val === "string") ? val : JSON.stringify(val);
                return __hostStorage("set", String(space || ""), String(key || ""), encoded);
            },
            delete: function(space, key) {
                return __hostStorage("delete", String(space || ""), String(key || ""), "");
            }
        };
        globalThis.joinUrl = function(base, part) {
            return __hostJoin(String(base || ""), String(part || ""));
        };
        globalThis.getProxy = function() {
            return globalThis.__drpyProxy || globalThis.__proxyAddress;
        };
        globalThis.atob = function(s) { return __hostBase64(String(s || ""), false); };
        globalThis.btoa = function(s) { return __hostBase64(String(s || ""), true); };
        globalThis.crypto = {
            getRandomValues: function(array) {
                var bytes = __bridgeJson(__hostRandom(array.byteLength));
                new Uint8Array(array.buffer, array.byteOffset, array.byteLength).set(bytes);
                return array;
            }
        };
        globalThis.rsaPkcs1 = function(operation, key, input) {
            try { return __bridgeJson(__hostRsaPkcs1(String(operation || ""), String(key || ""), String(input || ""))); }
            catch (e) { unsupportedFeature("drpy_crypto_invalid"); }
        };
        globalThis.rsaPublicEncrypt = function(pem, dataB64) {
            try { return __bridgeJson(__hostRsaPubEnc(String(pem || ""), String(dataB64 || ""))); }
            catch (e) { unsupportedFeature("drpy_crypto_invalid"); }
        };
        globalThis.zlibInflate = function(mode, inputB64) {
            try { return __bridgeJson(__hostZlib(String(mode || ""), String(inputB64 || ""), 2 * 1024 * 1024)); }
            catch (e) { unsupportedFeature("drpy_crypto_invalid"); }
        };
        globalThis.nodeCipher = function(op, algo, keyB64, ivB64, dataB64, tagB64) {
            try {
                return __bridgeJson(__hostCipher(
                    String(op || ""),
                    String(algo || ""),
                    String(keyB64 || ""),
                    String(ivB64 || ""),
                    String(dataB64 || ""),
                    String(tagB64 || "")
                ));
            } catch (e) {
                unsupportedFeature("drpy_crypto_invalid");
            }
        };

        (function() {
            var B64_ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
            var B64_LOOKUP = new Int16Array(128).fill(-1);
            for (var i = 0; i < B64_ALPHA.length; i++) B64_LOOKUP[B64_ALPHA.charCodeAt(i)] = i;
            B64_LOOKUP["-".charCodeAt(0)] = 62;
            B64_LOOKUP["_".charCodeAt(0)] = 63;

            function encodeUtf8(str) {
                var out = [];
                for (var i = 0; i < str.length; i++) {
                    var c = str.charCodeAt(i);
                    if (c >= 0xd800 && c <= 0xdbff && i + 1 < str.length) {
                        var next = str.charCodeAt(i + 1);
                        if (next >= 0xdc00 && next <= 0xdfff) {
                            c = ((c - 0xd800) << 10) + (next - 0xdc00) + 0x10000;
                            i++;
                        }
                    }
                    if (c < 0x80) out.push(c);
                    else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
                    else if (c < 0x10000) out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
                    else out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 0x3f), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
                }
                return new Uint8Array(out);
            }

            function decodeUtf8(bytes, fatal) {
                var chunks = [], part = "";
                for (var i = 0; i < bytes.length; ) {
                    var b0 = bytes[i++];
                    if (b0 < 0x80) {
                        part += String.fromCharCode(b0);
                    } else if ((b0 & 0xe0) === 0xc0) {
                        if (i >= bytes.length) { if (fatal) throw new TypeError("Invalid UTF-8"); part += "\ufffd"; break; }
                        var b1 = bytes[i++];
                        if ((b1 & 0xc0) !== 0x80) { if (fatal) throw new TypeError("Invalid UTF-8"); i--; part += "\ufffd"; continue; }
                        var cp = ((b0 & 0x1f) << 6) | (b1 & 0x3f);
                        if (cp < 0x80) { if (fatal) throw new TypeError("Invalid UTF-8"); part += "\ufffd"; }
                        else part += String.fromCharCode(cp);
                    } else if ((b0 & 0xf0) === 0xe0) {
                        if (i + 1 >= bytes.length) { if (fatal) throw new TypeError("Invalid UTF-8"); part += "\ufffd"; break; }
                        var b1e = bytes[i++], b2e = bytes[i++];
                        if ((b1e & 0xc0) !== 0x80 || (b2e & 0xc0) !== 0x80) { if (fatal) throw new TypeError("Invalid UTF-8"); i -= 2; part += "\ufffd"; continue; }
                        var cpe = ((b0 & 0x0f) << 12) | ((b1e & 0x3f) << 6) | (b2e & 0x3f);
                        if (cpe < 0x800 || (cpe >= 0xd800 && cpe <= 0xdfff)) { if (fatal) throw new TypeError("Invalid UTF-8"); part += "\ufffd"; }
                        else part += String.fromCharCode(cpe);
                    } else if ((b0 & 0xf8) === 0xf0) {
                        if (i + 2 >= bytes.length) { if (fatal) throw new TypeError("Invalid UTF-8"); part += "\ufffd"; break; }
                        var b1f = bytes[i++], b2f = bytes[i++], b3f = bytes[i++];
                        if ((b1f & 0xc0) !== 0x80 || (b2f & 0xc0) !== 0x80 || (b3f & 0xc0) !== 0x80) { if (fatal) throw new TypeError("Invalid UTF-8"); i -= 3; part += "\ufffd"; continue; }
                        var cpf = ((b0 & 0x07) << 18) | ((b1f & 0x3f) << 12) | ((b2f & 0x3f) << 6) | (b3f & 0x3f);
                        if (cpf < 0x10000 || cpf > 0x10ffff) { if (fatal) throw new TypeError("Invalid UTF-8"); part += "\ufffd"; }
                        else {
                            var v = cpf - 0x10000;
                            part += String.fromCharCode(0xd800 | (v >> 10), 0xdc00 | (v & 0x3ff));
                        }
                    } else {
                        if (fatal) throw new TypeError("Invalid UTF-8");
                        part += "\ufffd";
                    }
                    if (part.length >= 4096) { chunks.push(part); part = ""; }
                }
                chunks.push(part);
                return chunks.join("");
            }

            function encodeBase64(bytes) {
                var chunks = [], part = "";
                for (var i = 0; i < bytes.length; i += 3) {
                    var a = bytes[i], b = i + 1 < bytes.length ? bytes[i + 1] : 0, c = i + 2 < bytes.length ? bytes[i + 2] : 0;
                    part += B64_ALPHA[a >> 2] + B64_ALPHA[((a & 3) << 4) | (b >> 4)] +
                        (i + 1 < bytes.length ? B64_ALPHA[((b & 15) << 2) | (c >> 6)] : "=") +
                        (i + 2 < bytes.length ? B64_ALPHA[c & 63] : "=");
                    if (part.length >= 4096) { chunks.push(part); part = ""; }
                }
                chunks.push(part);
                return chunks.join("");
            }

            function decodeBase64(str) {
                var clean = String(str).replace(/[^A-Za-z0-9+/=_-]/g, "");
                var out = [], bits = 0, count = 0;
                for (var i = 0; i < clean.length; i++) {
                    var ch = clean.charCodeAt(i);
                    if (ch === 61) break;
                    var v = ch < 128 ? B64_LOOKUP[ch] : -1;
                    if (v < 0) continue;
                    bits = (bits << 6) | v;
                    count += 6;
                    if (count >= 8) {
                        count -= 8;
                        out.push((bits >> count) & 0xff);
                    }
                }
                return new Uint8Array(out);
            }

            function encodeHex(bytes) {
                var HEX = "0123456789abcdef", chunks = [], part = "";
                for (var i = 0; i < bytes.length; i++) {
                    var b = bytes[i];
                    part += HEX[b >> 4] + HEX[b & 15];
                    if (part.length >= 4096) { chunks.push(part); part = ""; }
                }
                chunks.push(part);
                return chunks.join("");
            }

            function decodeHex(str) {
                var s = String(str), len = s.length >> 1, out = new Uint8Array(len);
                for (var i = 0; i < len; i++) {
                    var hi = parseInt(s[i * 2], 16), lo = parseInt(s[i * 2 + 1], 16);
                    if (Number.isNaN(hi) || Number.isNaN(lo)) return out.subarray(0, i);
                    out[i] = (hi << 4) | lo;
                }
                return out;
            }

            function encodeString(str, encoding) {
                var enc = String(encoding || "utf8").toLowerCase().replace("-", "");
                if (enc === "utf8") return encodeUtf8(str);
                if (enc === "latin1" || enc === "binary" || enc === "ascii") {
                    var out = new Uint8Array(str.length);
                    for (var i = 0; i < str.length; i++) out[i] = str.charCodeAt(i) & 0xff;
                    return out;
                }
                if (enc === "hex") return decodeHex(str);
                if (enc === "base64" || enc === "base64url") return decodeBase64(str);
                if (enc === "utf16le" || enc === "ucs2") {
                    var u = new Uint8Array(str.length * 2);
                    for (var j = 0; j < str.length; j++) {
                        var ch = str.charCodeAt(j);
                        u[j * 2] = ch & 0xff;
                        u[j * 2 + 1] = ch >> 8;
                    }
                    return u;
                }
                return encodeUtf8(str);
            }

            class Buffer extends Uint8Array {
                static isBuffer(v) { return v instanceof Buffer; }
                static alloc(size, fill, encoding) {
                    var b = new Buffer(size >>> 0);
                    if (fill !== undefined && fill !== 0) b.fill(fill, 0, b.length, encoding);
                    return b;
                }
                static allocUnsafe(size) { return new Buffer(size >>> 0); }
                static allocUnsafeSlow(size) { return new Buffer(size >>> 0); }
                static byteLength(val, encoding) {
                    if (typeof val === "string") return encodeString(val, encoding).length;
                    if (val && typeof val.byteLength === "number") return val.byteLength;
                    return 0;
                }
                static concat(list, totalLength) {
                    var len = totalLength;
                    if (len === undefined) {
                        len = 0;
                        for (var i = 0; i < list.length; i++) len += list[i].length;
                    }
                    var out = new Buffer(len), offset = 0;
                    for (var j = 0; j < list.length && offset < len; j++) {
                        var item = list[j], copyLen = Math.min(item.length, len - offset);
                        out.set(item.subarray ? item.subarray(0, copyLen) : item.slice(0, copyLen), offset);
                        offset += copyLen;
                    }
                    return out;
                }
                static from(value, encodingOrOffset, length) {
                    if (typeof value === "string") {
                        var bytes = encodeString(value, encodingOrOffset);
                        var b = new Buffer(bytes.length);
                        b.set(bytes);
                        return b;
                    }
                    if (value instanceof ArrayBuffer) {
                        var off = encodingOrOffset || 0;
                        var len = length !== undefined ? length : (value.byteLength - off);
                        return new Buffer(value, off, len);
                    }
                    if (ArrayBuffer.isView(value)) {
                        var view = new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
                        var c = new Buffer(view.length);
                        c.set(view);
                        return c;
                    }
                    if (Array.isArray(value) || (value && typeof value.length === "number")) {
                        var a = new Buffer(value.length);
                        for (var i = 0; i < value.length; i++) a[i] = value[i] & 0xff;
                        return a;
                    }
                    throw new TypeError("Unsupported Buffer.from input");
                }
                subarray(start, end) {
                    var view = super.subarray(start, end);
                    return new Buffer(view.buffer, view.byteOffset, view.byteLength);
                }
                slice(start, end) { return this.subarray(start, end); }
                toString(encoding, start, end) {
                    var s = start || 0, e = end !== undefined ? end : this.length;
                    var view = (s === 0 && e === this.length) ? this : super.subarray(s, e);
                    var enc = String(encoding || "utf8").toLowerCase().replace("-", "");
                    if (enc === "utf8") return decodeUtf8(view, false);
                    if (enc === "latin1" || enc === "binary" || enc === "ascii") {
                        var chunks = [], part = "";
                        for (var i = 0; i < view.length; i++) {
                            part += String.fromCharCode(enc === "ascii" ? (view[i] & 0x7f) : view[i]);
                            if (part.length >= 4096) { chunks.push(part); part = ""; }
                        }
                        chunks.push(part);
                        return chunks.join("");
                    }
                    if (enc === "hex") return encodeHex(view);
                    if (enc === "base64") return encodeBase64(view);
                    if (enc === "base64url") return encodeBase64(view).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
                    if (enc === "utf16le" || enc === "ucs2") {
                        var uc = [], up = "";
                        for (var j = 0; j + 1 < view.length; j += 2) {
                            up += String.fromCharCode(view[j] | (view[j + 1] << 8));
                            if (up.length >= 4096) { uc.push(up); up = ""; }
                        }
                        uc.push(up);
                        return uc.join("");
                    }
                    return decodeUtf8(view, false);
                }
                equals(other) {
                    if (!other || typeof other.length !== "number" || this.length !== other.length) return false;
                    for (var i = 0; i < this.length; i++) if (this[i] !== other[i]) return false;
                    return true;
                }
                copy(target, targetStart = 0, sourceStart = 0, sourceEnd = this.length) {
                    var src = super.subarray(sourceStart, sourceEnd);
                    var len = Math.min(src.length, Math.max(0, target.length - targetStart));
                    target.set(src.subarray(0, len), targetStart);
                    return len;
                }
                fill(value, offset = 0, end = this.length, encoding) {
                    if (typeof value === "string") {
                        var bytes = encodeString(value, encoding);
                        if (!bytes.length) return super.fill(0, offset, end);
                        for (var i = offset; i < end; i++) this[i] = bytes[(i - offset) % bytes.length];
                        return this;
                    }
                    return super.fill(value & 0xff, offset, end);
                }
                indexOf(val, byteOffset = 0, encoding) {
                    var start = byteOffset < 0 ? Math.max(0, this.length + byteOffset) : byteOffset;
                    if (typeof val === "number") {
                        var b = val & 0xff;
                        for (var i = start; i < this.length; i++) if (this[i] === b) return i;
                        return -1;
                    }
                    var needle = typeof val === "string" ? encodeString(val, encoding) : val;
                    if (!needle || needle.length === 0) return start <= this.length ? start : -1;
                    var limit = this.length - needle.length;
                    outer: for (var j = start; j <= limit; j++) {
                        for (var k = 0; k < needle.length; k++) if (this[j + k] !== needle[k]) continue outer;
                        return j;
                    }
                    return -1;
                }
                readUInt8(o = 0) { return this[o]; }
                readInt8(o = 0) { var v = this[o]; return v > 127 ? v - 256 : v; }
                readUInt16LE(o = 0) { return this[o] | (this[o + 1] << 8); }
                readUInt16BE(o = 0) { return (this[o] << 8) | this[o + 1]; }
                readInt16LE(o = 0) { var v = this.readUInt16LE(o); return v > 0x7fff ? v - 0x10000 : v; }
                readInt16BE(o = 0) { var v = this.readUInt16BE(o); return v > 0x7fff ? v - 0x10000 : v; }
                readUInt32LE(o = 0) { return ((this[o] | (this[o + 1] << 8) | (this[o + 2] << 16)) + this[o + 3] * 0x1000000); }
                readUInt32BE(o = 0) { return (this[o] * 0x1000000 + ((this[o + 1] << 16) | (this[o + 2] << 8) | this[o + 3])); }
                readInt32LE(o = 0) { return this[o] | (this[o + 1] << 8) | (this[o + 2] << 16) | (this[o + 3] << 24); }
                readInt32BE(o = 0) { return (this[o] << 24) | (this[o + 1] << 16) | (this[o + 2] << 8) | this[o + 3]; }
                writeUInt8(v, o = 0) { this[o] = v & 0xff; return o + 1; }
                writeUInt16LE(v, o = 0) { this[o] = v & 0xff; this[o + 1] = (v >>> 8) & 0xff; return o + 2; }
                writeUInt16BE(v, o = 0) { this[o] = (v >>> 8) & 0xff; this[o + 1] = v & 0xff; return o + 2; }
                writeUInt32LE(v, o = 0) { this[o] = v & 0xff; this[o + 1] = (v >>> 8) & 0xff; this[o + 2] = (v >>> 16) & 0xff; this[o + 3] = (v >>> 24) & 0xff; return o + 4; }
                writeUInt32BE(v, o = 0) { this[o] = (v >>> 24) & 0xff; this[o + 1] = (v >>> 16) & 0xff; this[o + 2] = (v >>> 8) & 0xff; this[o + 3] = v & 0xff; return o + 4; }
            }
            ["from", "alloc", "allocUnsafe", "allocUnsafeSlow", "isBuffer", "concat", "byteLength"].forEach(function(k) {
                var d = Object.getOwnPropertyDescriptor(Buffer, k);
                if (d) Object.defineProperty(Buffer, k, Object.assign({}, d, { enumerable: true }));
            });
            globalThis.Buffer = Buffer;

            globalThis.TextEncoder = class TextEncoder {
                get encoding() { return "utf-8"; }
                encode(str = "") { return encodeUtf8(String(str)); }
            };
            globalThis.TextDecoder = class TextDecoder {
                constructor(encoding = "utf-8", options = {}) {
                    this.encoding = String(encoding || "utf-8").toLowerCase();
                    this.fatal = Boolean(options && options.fatal);
                }
                decode(input) {
                    if (!input) return "";
                    var bytes = input instanceof ArrayBuffer
                        ? new Uint8Array(input)
                        : ArrayBuffer.isView(input)
                            ? new Uint8Array(input.buffer, input.byteOffset, input.byteLength)
                            : new Uint8Array(input);
                    var enc = this.encoding.replace(/[-_]/g, "");
                    if (enc === "utf8") return decodeUtf8(bytes, this.fatal);
                    if (enc === "latin1" || enc === "iso88591" || enc === "ascii" || enc === "windows1252") {
                        return Buffer.from(bytes).toString("latin1");
                    }
                    if (enc === "utf16le" || enc === "ucs2") return Buffer.from(bytes).toString("utf16le");
                    return decodeUtf8(bytes, this.fatal);
                }
            };

            class URLSearchParams {
                constructor(init) {
                    this._entries = [];
                    this._onChange = null;
                    if (typeof init === "string") {
                        var q = init.startsWith("?") ? init.slice(1) : init;
                        if (q) {
                            q.split("&").forEach((part) => {
                                if (!part) return;
                                var eq = part.indexOf("=");
                                var k = eq >= 0 ? part.slice(0, eq) : part;
                                var v = eq >= 0 ? part.slice(eq + 1) : "";
                                this._entries.push([
                                    decodeURIComponent(k.replace(/\+/g, " ")),
                                    decodeURIComponent(v.replace(/\+/g, " "))
                                ]);
                            });
                        }
                    } else if (init && typeof init === "object") {
                        if (Array.isArray(init)) {
                            init.forEach((p) => this._entries.push([String(p[0]), String(p[1])]));
                        } else {
                            Object.keys(init).forEach((k) => this._entries.push([k, String(init[k])]));
                        }
                    }
                }
                _notify() { if (this._onChange) this._onChange(); }
                append(n, v) { this._entries.push([String(n), String(v)]); this._notify(); }
                delete(n) { var k = String(n); this._entries = this._entries.filter((e) => e[0] !== k); this._notify(); }
                get(n) { var k = String(n); var f = this._entries.find((e) => e[0] === k); return f ? f[1] : null; }
                getAll(n) { var k = String(n); return this._entries.filter((e) => e[0] === k).map((e) => e[1]); }
                has(n) { var k = String(n); return this._entries.some((e) => e[0] === k); }
                set(n, v) {
                    var k = String(n), val = String(v), found = false, next = [];
                    for (var i = 0; i < this._entries.length; i++) {
                        if (this._entries[i][0] === k) { if (!found) { next.push([k, val]); found = true; } }
                        else next.push(this._entries[i]);
                    }
                    if (!found) next.push([k, val]);
                    this._entries = next;
                    this._notify();
                }
                entries() { return this._entries[Symbol.iterator](); }
                keys() { return this._entries.map((e) => e[0])[Symbol.iterator](); }
                values() { return this._entries.map((e) => e[1])[Symbol.iterator](); }
                forEach(cb, thisArg) { this._entries.forEach((e) => cb.call(thisArg, e[1], e[0], this)); }
                [Symbol.iterator]() { return this.entries(); }
                toString() {
                    return this._entries.map((e) => encodeURIComponent(e[0]) + "=" + encodeURIComponent(e[1])).join("&");
                }
            }
            globalThis.URLSearchParams = URLSearchParams;

            class URL {
                constructor(input, base) {
                    var parsed = JSON.parse(__hostParseUrl(String(input), base !== undefined ? String(base) : ""));
                    if (parsed.error) throw new TypeError(parsed.error);
                    this.protocol = parsed.protocol;
                    this.username = parsed.username;
                    this.password = parsed.password;
                    this.hostname = parsed.hostname;
                    this.port = parsed.port;
                    this.pathname = parsed.pathname;
                    this._search = parsed.search;
                    this.hash = parsed.hash;
                    this.searchParams = new URLSearchParams(this._search);
                    this.searchParams._onChange = () => {
                        var s = this.searchParams.toString();
                        this._search = s ? "?" + s : "";
                    };
                }
                get search() { return this._search; }
                set search(v) {
                    var s = String(v || "");
                    this._search = !s ? "" : (s.startsWith("?") ? s : "?" + s);
                    this.searchParams = new URLSearchParams(this._search);
                    this.searchParams._onChange = () => {
                        var qs = this.searchParams.toString();
                        this._search = qs ? "?" + qs : "";
                    };
                }
                get host() { return this.port ? this.hostname + ":" + this.port : this.hostname; }
                get origin() {
                    if (this.protocol === "http:" || this.protocol === "https:" || this.protocol === "pkg:") {
                        return this.protocol + "//" + this.host;
                    }
                    return "null";
                }
                get href() {
                    var auth = "";
                    if (this.username || this.password) {
                        auth = this.username + (this.password ? ":" + this.password : "") + "@";
                    }
                    return this.protocol + "//" + auth + this.host + this.pathname + this._search + this.hash;
                }
                toString() { return this.href; }
                toJSON() { return this.href; }
            }
            globalThis.URL = URL;
        })();
        """#
        let cChars = bootstrapJs.utf8CString
        let len = max(0, cChars.count - 1)
        let res = cChars.withUnsafeBufferPointer { ptr in
            "bootstrap.js".withCString { fPtr in
                JS_Eval(ctx, ptr.baseAddress, len, fPtr, Int32(JS_EVAL_TYPE_GLOBAL))
            }
        }
        if JS_IsException(res) {
            let msg = extractExceptionMessage(ctx: ctx)
            throw MarcoError.scriptExecutionFailed("Bootstrap failed: \(msg)")
        }
        JS_FreeValue(ctx, res)
    }

    fileprivate func handleNativeCallback(
        ctx: OpaquePointer,
        argc: Int32,
        argv: UnsafeMutablePointer<JSValue>?,
        magic: Int32
    ) -> JSValue {
        func argString(_ index: Int) -> String {
            guard let argv = argv, index < Int(argc) else { return "" }
            return jsValueToString(ctx: ctx, value: argv[index])
        }
        func argInt(_ index: Int, fallback: Int = 0) -> Int {
            guard let argv = argv, index < Int(argc) else { return fallback }
            var out: Int64 = Int64(fallback)
            _ = JS_ToInt64(ctx, &out, argv[index])
            return Int(out)
        }
        func argArrayBuffer(_ index: Int) -> Data? {
            guard let argv = argv, index < Int(argc) else { return nil }
            var size: Int = 0
            guard let ptr = JS_GetArrayBuffer(ctx, &size, argv[index]) else { return nil }
            return Data(bytes: ptr, count: size)
        }
        func jsonBridgeOk(_ value: Any) -> JSValue {
            let payload: [String: Any] = ["value": value]
            let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"value\":null}".utf8)
            return newJsString(ctx: ctx, String(decoding: data, as: UTF8.self))
        }
        func jsonBridgeError(_ code: String) -> JSValue {
            let payload: [String: Any] = ["error": code]
            let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"error\":\"drpy_host_error\"}".utf8)
            return newJsString(ctx: ctx, String(decoding: data, as: UTF8.self))
        }

        switch NativeCallbackMagic(rawValue: magic) {
        case .httpReq:
            let rawUrlStr = argString(0)
            let optionsRaw = argString(1)
            let sourceEncoding = argString(2)
            let options = (try? JSONSerialization.jsonObject(with: Data(optionsRaw.utf8))) as? [String: Any] ?? [:]

            let resolvedUrlStr: String
            if !isPrivate && NetdiskCredentialSyncBridge.isVirtualLocalConfigUrl(rawUrlStr) {
                resolvedUrlStr = rawUrlStr.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if originUrlString.isEmpty {
                resolvedUrlStr = rawUrlStr
            } else {
                resolvedUrlStr = CmsParser.resolveUrl(base: originUrlString, relative: rawUrlStr)
            }

            if !isPrivate,
               let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(for: resolvedUrlStr)
            {
                let bufferMode = (options["buffer"] as? NSNumber)?.intValue ?? 0
                let explicitEncoding = (options["encoding"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let syntheticResp = JsHttpResponse(
                    statusCode: 200,
                    headers: ["content-type": virtual.contentType],
                    body: virtual.data,
                    finalUrl: resolvedUrlStr
                )
                let contentVal: Any
                if bufferMode == 1 {
                    contentVal = syntheticResp.body.map { Int($0) }
                } else if bufferMode == 2 {
                    contentVal = syntheticResp.body.base64EncodedString()
                } else if bufferMode == 3 {
                    contentVal = ConfigDecoder.gunzipIfNeeded(syntheticResp.body).map { Int($0) }
                } else {
                    let preferred = !explicitEncoding.isEmpty
                        ? explicitEncoding
                        : (!sourceEncoding.isEmpty ? sourceEncoding : nil)
                    contentVal = ConfigDecoder.decodeText(
                        syntheticResp.body,
                        preferredEncoding: preferred,
                        contentType: virtual.contentType
                    )
                }
                let respObj: [String: Any] = [
                    "code": syntheticResp.statusCode,
                    "headers": syntheticResp.headers,
                    "content": contentVal,
                    "url": syntheticResp.finalUrl,
                ]
                let jsonData = (try? JSONSerialization.data(withJSONObject: respObj)) ?? Data("{}".utf8)
                return newJsString(ctx: ctx, String(decoding: jsonData, as: UTF8.self))
            }

            if resolvedUrlStr.lowercased().hasPrefix("pkg://") {
                let method = ((options["method"] as? String) ?? "GET").uppercased()
                if method == "GET", let text = localModules[resolvedUrlStr] {
                    let bufferMode = (options["buffer"] as? NSNumber)?.intValue ?? 0
                    let rawBytes = Data(text.utf8)
                    let content: Any
                    if bufferMode == 1 || bufferMode == 3 {
                        content = rawBytes.map { Int($0) }
                    } else if bufferMode == 2 {
                        content = rawBytes.base64EncodedString()
                    } else {
                        content = text
                    }
                    let contentType = resolvedUrlStr.lowercased().hasSuffix(".json") ? "application/json" : "text/javascript"
                    let respObj: [String: Any] = [
                        "code": 200,
                        "content": content,
                        "headers": ["content-type": contentType],
                        "url": resolvedUrlStr,
                    ]
                    let jsonData = (try? JSONSerialization.data(withJSONObject: respObj)) ?? Data("{}".utf8)
                    return newJsString(ctx: ctx, String(decoding: jsonData, as: UTF8.self))
                }
                let errObj: [String: Any] = ["code": 0, "headers": [:], "content": "", "error": "drpy_local_module_missing"]
                let jsonData = (try? JSONSerialization.data(withJSONObject: errObj)) ?? Data("{}".utf8)
                return newJsString(ctx: ctx, String(decoding: jsonData, as: UTF8.self))
            }

            operationRequestCount += 1
            if operationRequestCount > Self.maxRequestsPerOperation {
                let errObj: [String: Any] = [
                    "code": 0,
                    "headers": [:],
                    "content": "",
                    "url": resolvedUrlStr,
                    "error": "单次脚本操作的网络请求过多（上限 \(Self.maxRequestsPerOperation) 次）",
                ]
                let jsonData = (try? JSONSerialization.data(withJSONObject: errObj)) ?? Data("{}".utf8)
                return newJsString(ctx: ctx, String(decoding: jsonData, as: UTF8.self))
            }

            let method = ((options["method"] as? String) ?? "GET").uppercased()
            var headers: [String: String] = [:]
            if !defaultOriginHeaders.isEmpty,
               let targetHost = URL(string: CmsParser.normalizeUrl(resolvedUrlStr))?.host?.lowercased(),
               let originHost = URL(string: CmsParser.normalizeUrl(originUrlString))?.host?.lowercased(),
               targetHost == originHost
            {
                headers = defaultOriginHeaders
            }
            if let hObj = options["headers"] as? [String: Any] {
                for (k, v) in hObj where !(v is NSNull) {
                    headers[k] = String(describing: v)
                }
            }
            let existingUaValue = headers.first(where: { $0.key.lowercased() == "user-agent" })?.value
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !defaultSiteUserAgent.isEmpty && existingUaValue.isEmpty {
                headers["User-Agent"] = defaultSiteUserAgent
            }

            let postType = ((options["postType"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var bodyData: Data?
            if let bodyB64 = options["bodyBase64"] as? String {
                let cleanB64 = bodyB64.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let decoded = Data(base64Encoded: cleanB64),
                      decoded.count <= Self.maxHttpResponseBytes
                else {
                    let errObj: [String: Any] = [
                        "code": 0,
                        "headers": [:],
                        "content": "",
                        "url": resolvedUrlStr,
                        "error": "Invalid or oversized bodyBase64 payload",
                    ]
                    let jsonData = (try? JSONSerialization.data(withJSONObject: errObj)) ?? Data("{}".utf8)
                    return newJsString(ctx: ctx, String(decoding: jsonData, as: UTF8.self))
                }
                bodyData = decoded
            } else if let bodyStr = options["body"] as? String {
                bodyData = Data(bodyStr.utf8)
            } else if let bodyBytes = options["body"] as? [Any] {
                var raw = Data()
                raw.reserveCapacity(bodyBytes.count)
                for item in bodyBytes {
                    if let n = item as? NSNumber {
                        raw.append(UInt8(truncatingIfNeeded: n.intValue))
                    }
                }
                bodyData = raw
            } else if let dataObj = options["data"] {
                if let s = dataObj as? String {
                    bodyData = Data(s.utf8)
                } else if postType == "form", let dict = dataObj as? [String: Any] {
                    var allowed = CharacterSet.urlQueryAllowed
                    allowed.remove(charactersIn: "&+=?#/")
                    let formBody = dict
                        .sorted(by: { $0.key < $1.key })
                        .compactMap { k, v -> String? in
                            guard !(v is NSNull) else { return nil }
                            let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
                            let sv = String(describing: v)
                            let ev = sv.addingPercentEncoding(withAllowedCharacters: allowed) ?? sv
                            return "\(ek)=\(ev)"
                        }
                        .joined(separator: "&")
                    bodyData = Data(formBody.utf8)
                    if headers.keys.allSatisfy({ $0.lowercased() != "content-type" }) {
                        headers["Content-Type"] = "application/x-www-form-urlencoded"
                    }
                } else if JSONSerialization.isValidJSONObject(dataObj),
                          let encoded = try? JSONSerialization.data(withJSONObject: dataObj)
                {
                    bodyData = encoded
                    if headers.keys.allSatisfy({ $0.lowercased() != "content-type" }) {
                        headers["Content-Type"] = "application/json; charset=utf-8"
                    }
                }
            }
            if let bodyData = bodyData, bodyData.count > Self.maxHttpResponseBytes {
                let errObj: [String: Any] = [
                    "code": 0,
                    "headers": [:],
                    "content": "",
                    "url": resolvedUrlStr,
                    "error": "Request body exceeds 6 MiB limit",
                ]
                let jsonData = (try? JSONSerialization.data(withJSONObject: errObj)) ?? Data("{}".utf8)
                return newJsString(ctx: ctx, String(decoding: jsonData, as: UTF8.self))
            }

            let followRedirects: Bool = {
                guard let raw = options["redirect"] else { return true }
                if let b = raw as? Bool { return b }
                if let n = raw as? NSNumber { return n.intValue != 0 }
                if let s = raw as? String {
                    let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return !(lower == "0" || lower == "false")
                }
                return true
            }()

            let timeoutMs = (options["timeout"] as? NSNumber)?.doubleValue
                ?? (options["callTimeout"] as? NSNumber)?.doubleValue
                ?? 10_000
            let remainingSec: TimeInterval = {
                let d = interruptState.currentDeadline()
                guard d > 0 else { return min(max(timeoutMs / 1000.0, 0.5), 15.0) }
                let now = DispatchTime.now().uptimeNanoseconds
                if now >= d { return 0.05 }
                return min(Double(d - now) / 1_000_000_000.0, timeoutMs / 1000.0)
            }()

            let activeOpId = interruptState.currentActiveOpId()
            if interruptState.isAborted() || interruptState.isOperationCancelled(activeOpId) {
                let errObj: [String: Any] = [
                    "code": 0,
                    "headers": [:],
                    "content": "",
                    "url": resolvedUrlStr,
                    "error": "Script execution aborted",
                ]
                let jsonData = (try? JSONSerialization.data(withJSONObject: errObj)) ?? Data("{}".utf8)
                return newJsString(ctx: ctx, String(decoding: jsonData, as: UTF8.self))
            }

            let bufferMode = (options["buffer"] as? NSNumber)?.intValue ?? 0
            let explicitEncoding = (options["encoding"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let transport = self.internalHttpTransport
            let isPrivateSite = self.isPrivate
            let responseBox = LockedResultBox<[String: Any]>()
            let waiter = AbortableWaiter()
            guard abortCoordinator.registerWaiter(waiter, opId: activeOpId) else {
                let errObj: [String: Any] = [
                    "code": 0,
                    "headers": [:],
                    "content": "",
                    "url": resolvedUrlStr,
                    "error": "Script execution aborted",
                ]
                let jsonData = (try? JSONSerialization.data(withJSONObject: errObj)) ?? Data("{}".utf8)
                return newJsString(ctx: ctx, String(decoding: jsonData, as: UTF8.self))
            }
            if interruptState.isAborted() || interruptState.isOperationCancelled(activeOpId) {
                abortCoordinator.unregisterWaiter(waiter)
                let errObj: [String: Any] = [
                    "code": 0,
                    "headers": [:],
                    "content": "",
                    "url": resolvedUrlStr,
                    "error": "Script execution aborted",
                ]
                let jsonData = (try? JSONSerialization.data(withJSONObject: errObj)) ?? Data("{}".utf8)
                return newJsString(ctx: ctx, String(decoding: jsonData, as: UTF8.self))
            }
            httpQueue.async {
                defer { waiter.signalOnce() }
                if waiter.isSignaled { return }
                do {
                    let resp = try transport(
                        resolvedUrlStr,
                        method,
                        headers,
                        bodyData,
                        max(0.1, remainingSec),
                        followRedirects,
                        activeOpId
                    )
                    if resp.body.count > Self.maxHttpResponseBytes {
                        throw MarcoError.networkFailure("JS HTTP response exceeds 6 MiB limit")
                    }
                    let effectiveFinalUrl = resp.finalUrl.isEmpty ? resolvedUrlStr : resp.finalUrl
                    let effectiveBody: Data
                    if !isPrivateSite && (200...299).contains(resp.statusCode) {
                        let overlayTarget = NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(effectiveFinalUrl)
                            ? effectiveFinalUrl
                            : resolvedUrlStr
                        if NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(overlayTarget) {
                            effectiveBody = NetdiskCredentialSyncBridge.overlayRemoteConfigData(
                                resp.body,
                                urlString: overlayTarget,
                                isPrivate: false
                            )
                        } else {
                            effectiveBody = resp.body
                        }
                    } else {
                        effectiveBody = resp.body
                    }
                    var cleanHeaders: [String: String] = [:]
                    for (hk, hv) in resp.headers {
                        let sk = hk.replacingOccurrences(of: "\r", with: "")
                            .replacingOccurrences(of: "\n", with: "")
                            .replacingOccurrences(of: "\0", with: "")
                        let sv = hv.replacingOccurrences(of: "\r", with: "")
                            .replacingOccurrences(of: "\n", with: "")
                            .replacingOccurrences(of: "\0", with: "")
                        if !sk.isEmpty { cleanHeaders[sk] = sv }
                    }
                    let contentVal: Any
                    if bufferMode == 1 {
                        contentVal = effectiveBody.map { Int($0) }
                    } else if bufferMode == 2 {
                        contentVal = effectiveBody.base64EncodedString()
                    } else if bufferMode == 3 {
                        let inflated = ConfigDecoder.gunzipIfNeeded(effectiveBody)
                        if inflated.count > Self.maxHttpResponseBytes {
                            throw MarcoError.networkFailure("JS HTTP decompressed response exceeds 6 MiB limit")
                        }
                        contentVal = inflated.map { Int($0) }
                    } else {
                        let contentType = cleanHeaders.first(where: { $0.key.lowercased() == "content-type" })?.value
                        let preferred = !explicitEncoding.isEmpty
                            ? explicitEncoding
                            : (!sourceEncoding.isEmpty ? sourceEncoding : nil)
                        contentVal = ConfigDecoder.decodeText(
                            effectiveBody,
                            preferredEncoding: preferred,
                            contentType: contentType
                        )
                    }
                    responseBox.store(
                        .success([
                            "code": resp.statusCode,
                            "headers": cleanHeaders,
                            "content": contentVal,
                            "url": effectiveFinalUrl,
                        ])
                    )
                } catch {
                    responseBox.store(
                        .success([
                            "code": 0,
                            "headers": [:],
                            "content": "",
                            "url": resolvedUrlStr,
                            "error": error.localizedDescription,
                        ])
                    )
                }
            }
            waiter.wait()
            abortCoordinator.unregisterWaiter(waiter)
            let responseDict: [String: Any]
            if interruptState.isAborted() || interruptState.isOperationCancelled(activeOpId) {
                responseDict = [
                    "code": 0,
                    "headers": [:],
                    "content": "",
                    "url": resolvedUrlStr,
                    "error": "Script execution aborted",
                ]
            } else {
                responseDict = (try? responseBox.load()) ?? [
                    "code": 0,
                    "headers": [:],
                    "content": "",
                    "url": resolvedUrlStr,
                    "error": "Empty HTTP transport result",
                ]
            }
            let jsonData = (try? JSONSerialization.data(withJSONObject: responseDict)) ?? Data("{}".utf8)
            return newJsString(ctx: ctx, String(decoding: jsonData, as: UTF8.self))

        case .storage:
            let op = argString(0)
            let space = argString(1)
            let key = argString(2)
            let val = argString(3)
            let compoundKey = "\(space)::\(key)"
            switch op {
            case "get":
                if let stored = kvStorage[compoundKey] as? String {
                    return newJsString(ctx: ctx, stored)
                }
                return newJsString(ctx: ctx, "")
            case "set":
                if kvStorage.count < 2048 {
                    kvStorage[compoundKey] = val
                    persistStorageIfConfigured()
                }
                return newJsString(ctx: ctx, "ok")
            case "delete":
                kvStorage.removeValue(forKey: compoundKey)
                persistStorageIfConfigured()
                return newJsString(ctx: ctx, "ok")
            default:
                return newJsString(ctx: ctx, "")
            }

        case .base64:
            let input = argString(0)
            let encodeFlag: Bool = {
                guard let argv = argv, argc >= 2 else { return false }
                return JS_ToBool(ctx, argv[1]) > 0
            }()
            if encodeFlag {
                let b64 = Data(input.utf8).base64EncodedString()
                return newJsString(ctx: ctx, b64)
            } else {
                var clean = input.components(separatedBy: .whitespacesAndNewlines).joined()
                while clean.count % 4 != 0 { clean.append("=") }
                let decoded = Data(base64Encoded: clean).map { String(decoding: $0, as: UTF8.self) } ?? ""
                return newJsString(ctx: ctx, decoded)
            }

        case .joinUrl:
            let base = argString(0)
            let part = argString(1)
            if !isPrivate && NetdiskCredentialSyncBridge.isVirtualLocalConfigUrl(part) {
                return newJsString(ctx: ctx, part.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let effectiveBase = base.isEmpty ? originUrlString : base
            return newJsString(ctx: ctx, CmsParser.resolveUrl(base: effectiveBase, relative: part))

        case .cryptoRandom:
            let count = argInt(0, fallback: -1)
            do {
                let bytes = try CatPawCrypto.randomBytes(count: count)
                return jsonBridgeOk(bytes.map { Int($0) })
            } catch {
                return jsonBridgeError(error.localizedDescription)
            }

        case .cryptoHash:
            let algo = argString(0)
            guard let data = argArrayBuffer(1) ?? CatPawCrypto.decodeLooseBase64(argString(1)) else {
                return cquickjs_throw_plain_error(ctx, "drpy_crypto_invalid")
            }
            do {
                let digest = try CatPawCrypto.hash(algorithm: algo, data: data)
                return newArrayBuffer(ctx: ctx, data: digest)
            } catch {
                return cquickjs_throw_plain_error(ctx, "drpy_crypto_invalid")
            }

        case .rsaPkcs1:
            do {
                let out = try CatPawCrypto.rsaPkcs1(
                    operation: argString(0),
                    keyBase64: argString(1),
                    inputBase64: argString(2)
                )
                return jsonBridgeOk(out)
            } catch {
                return jsonBridgeError("drpy_crypto_invalid")
            }

        case .rsaPubEnc:
            do {
                let out = try CatPawCrypto.rsaPublicEncrypt(pem: argString(0), dataBase64: argString(1))
                return jsonBridgeOk(out)
            } catch {
                return jsonBridgeError("drpy_crypto_invalid")
            }

        case .zlibInflate:
            let mode = argString(0)
            let maxOut = argInt(2, fallback: CatPawCrypto.maxZlibOutputBytes)
            if let rawBuf = argArrayBuffer(1) {
                do {
                    let inflated = try CatPawCrypto.zlibInflate(mode: mode, input: rawBuf, maxOutputLength: maxOut)
                    return newArrayBuffer(ctx: ctx, data: inflated)
                } catch {
                    return cquickjs_throw_plain_error(ctx, "drpy_crypto_invalid")
                }
            } else {
                do {
                    let outB64 = try CatPawCrypto.zlibInflateBase64(mode: mode, inputBase64: argString(1))
                    return jsonBridgeOk(outB64)
                } catch {
                    return jsonBridgeError("drpy_crypto_invalid")
                }
            }

        case .nodeCipher:
            do {
                let result = try CatPawCrypto.nodeCipher(
                    op: argString(0),
                    algo: argString(1),
                    keyBase64: argString(2),
                    ivBase64: argString(3),
                    dataBase64: argString(4),
                    tagBase64: argString(5)
                )
                return jsonBridgeOk(result)
            } catch {
                return jsonBridgeError("drpy_crypto_invalid")
            }

        case .parseUrl:
            return newJsString(ctx: ctx, Self.parseUrlJson(input: argString(0), base: argString(1)))

        case .readAsset:
            let name = argString(0)
            guard let reader = assetReader, let content = reader(name) else {
                return cquickjs_throw_plain_error(ctx, "guard_artifact_invalid")
            }
            return newJsString(ctx: ctx, content)

        case .readArtifact:
            guard let bytes = artifactBytes else {
                return cquickjs_throw_plain_error(ctx, "guard_artifact_invalid")
            }
            return newArrayBuffer(ctx: ctx, data: bytes)

        case .sleep:
            var ms: Double = 0
            if let argv = argv, argc >= 1 {
                _ = JS_ToFloat64(ctx, &ms, argv[0])
            }
            if !ms.isFinite || ms < 0 || ms > 5000 {
                return cquickjs_throw_plain_error(ctx, "sleep duration out of allowed range (0..5000ms)")
            }
            if interruptState.isCurrentOperationCancelled() {
                return cquickjs_throw_plain_error(ctx, "Script execution aborted")
            }
            if ms > 0 {
                let d = interruptState.currentDeadline()
                var sleepSec = ms / 1000.0
                if d > 0 {
                    let now = DispatchTime.now().uptimeNanoseconds
                    if now >= d {
                        return cquickjs_throw_plain_error(ctx, "Script execution timeout")
                    }
                    sleepSec = min(sleepSec, Double(d - now) / 1_000_000_000.0)
                }
                if sleepSec > 0 && !sleepInterruptibly(seconds: sleepSec) {
                    let reason = interruptState.isCurrentOperationCancelled() ? "Script execution aborted" : "Script execution timeout"
                    return cquickjs_throw_plain_error(ctx, reason)
                }
            }
            return cquickjs_undefined()

        case .encodeStr:
            let raw = argString(0)
            let encodingLabel = argString(1)
            return newJsString(ctx: ctx, Self.percentEncode(raw, charsetLabel: encodingLabel))

        case .decodeStr:
            let raw = argString(0)
            let encodingLabel = argString(1)
            return newJsString(ctx: ctx, Self.percentDecode(raw, charsetLabel: encodingLabel))

        case .none:
            return cquickjs_undefined()
        }
    }

    private func persistStorageIfConfigured() {
        guard let url = storageFileUrl else { return }
        guard JSONSerialization.isValidJSONObject(kvStorage),
              let data = try? JSONSerialization.data(withJSONObject: kvStorage),
              data.count <= 512 * 1024
        else {
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private static func percentEncode(_ input: String, charsetLabel: String) -> String {
        let encoding = ConfigDecoder.stringEncoding(forLabel: charsetLabel) ?? .utf8
        let data = input.data(using: encoding) ?? Data(input.utf8)
        var out = String()
        out.reserveCapacity(data.count * 2)
        for b in data {
            if (b >= 0x41 && b <= 0x5A)
                || (b >= 0x61 && b <= 0x7A)
                || (b >= 0x30 && b <= 0x39)
                || b == 0x2D || b == 0x5F || b == 0x2E || b == 0x7E
            {
                out.append(Character(UnicodeScalar(b)))
            } else {
                out.append(String(format: "%%%02X", b))
            }
        }
        return out
    }

    private static func percentDecode(_ input: String, charsetLabel: String) -> String {
        let utf8 = Array(input.utf8)
        var bytes = Data()
        bytes.reserveCapacity(utf8.count)
        var i = 0
        while i < utf8.count {
            let b = utf8[i]
            if b == 0x2B { // '+'
                bytes.append(0x20)
                i += 1
            } else if b == 0x25 && i + 2 < utf8.count,
                      let hi = hexVal(utf8[i + 1]),
                      let lo = hexVal(utf8[i + 2])
            {
                bytes.append((hi << 4) | lo)
                i += 3
            } else {
                bytes.append(b)
                i += 1
            }
        }
        return ConfigDecoder.decodeText(bytes, preferredEncoding: charsetLabel)
    }

    private static func hexVal(_ b: UInt8) -> UInt8? {
        if b >= 0x30 && b <= 0x39 { return b - 0x30 }
        if b >= 0x41 && b <= 0x46 { return b - 0x41 + 10 }
        if b >= 0x61 && b <= 0x66 { return b - 0x61 + 10 }
        return nil
    }

    private static func parseUrlJson(input: String, base: String) -> String {
        let resolved: String
        if !base.isEmpty {
            resolved = CmsParser.resolveUrl(base: base, relative: input)
        } else {
            resolved = input
        }
        guard let comps = URLComponents(string: resolved),
              let scheme = comps.scheme?.lowercased(),
              !scheme.isEmpty
        else {
            return "{\"error\":\"Invalid URL\"}"
        }
        let host = (comps.host ?? "").lowercased()
        var portStr = ""
        if let port = comps.port {
            let isDefault = (scheme == "http" && port == 80) || (scheme == "https" && port == 443)
            if !isDefault { portStr = String(port) }
        }
        let pathname = comps.percentEncodedPath.isEmpty ? "/" : comps.percentEncodedPath
        let search = comps.percentEncodedQuery.map { "?\($0)" } ?? ""
        let hash = comps.percentEncodedFragment.map { "#\($0)" } ?? ""
        let payload: [String: String] = [
            "protocol": "\(scheme):",
            "username": comps.user ?? "",
            "password": comps.password ?? "",
            "hostname": host,
            "port": portStr,
            "pathname": pathname,
            "search": search,
            "hash": hash,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else {
            return "{\"error\":\"Invalid URL\"}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func newArrayBuffer(ctx: OpaquePointer, data: Data) -> JSValue {
        if data.isEmpty {
            var emptyByte: UInt8 = 0
            return JS_NewArrayBufferCopy(ctx, &emptyByte, 0)
        }
        return data.withUnsafeBytes { rawBuf in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                var emptyByte: UInt8 = 0
                return JS_NewArrayBufferCopy(ctx, &emptyByte, 0)
            }
            return JS_NewArrayBufferCopy(ctx, ptr, data.count)
        }
    }

    private func sleepInterruptibly(seconds: TimeInterval) -> Bool {
        guard seconds > 0 else { return !interruptState.isCurrentOperationCancelled() }
        let targetNs = DispatchTime.now().uptimeNanoseconds &+ UInt64(seconds * 1_000_000_000)
        while true {
            if interruptState.isCurrentOperationCancelled() {
                return false
            }
            let now = DispatchTime.now().uptimeNanoseconds
            let deadline = interruptState.currentDeadline()
            if deadline > 0 && now >= deadline {
                return false
            }
            if now >= targetNs {
                return true
            }
            let remainingToTargetSec = Double(targetNs - now) / 1_000_000_000.0
            var slice = min(0.02, remainingToTargetSec)
            if deadline > 0 && deadline > now {
                let remainingToDeadlineSec = Double(deadline - now) / 1_000_000_000.0
                slice = min(slice, remainingToDeadlineSec)
            }
            if slice <= 0 {
                return false
            }
            Thread.sleep(forTimeInterval: slice)
        }
    }

    private func drainJobs(rt: OpaquePointer) throws {
        var safety = 0
        while JS_IsJobPending(rt) {
            if interruptState.isCurrentOperationCancelled() {
                throw interruptState.isAborted() ? MarcoError.cancelled : CancellationError()
            }
            var jobCtx: OpaquePointer?
            let rc = JS_ExecutePendingJob(rt, &jobCtx)
            if rc < 0 {
                if let jobCtx = jobCtx {
                    let err = extractExceptionMessage(ctx: jobCtx)
                    if interruptState.isCurrentOperationCancelled() {
                        throw interruptState.isAborted() ? MarcoError.cancelled : CancellationError()
                    }
                    throw MarcoError.scriptExecutionFailed(err)
                }
                throw MarcoError.scriptExecutionFailed("Promise microtask failed")
            }
            safety += 1
            if safety > 10_000 {
                throw MarcoError.scriptExecutionFailed("Promise microtask loop limit exceeded")
            }
        }
    }

    private func drainJobsAndTimers(ctx: OpaquePointer, rt: OpaquePointer) throws {
        try drainJobs(rt: rt)

        let global = JS_GetGlobalObject(ctx)
        defer { JS_FreeValue(ctx, global) }

        let nextFn = "__marcoNextTimerDelayMs".withCString { JS_GetPropertyStr(ctx, global, $0) }
        defer { JS_FreeValue(ctx, nextFn) }
        let fireFn = "__marcoFireDueTimers".withCString { JS_GetPropertyStr(ctx, global, $0) }
        defer { JS_FreeValue(ctx, fireFn) }

        guard JS_IsFunction(ctx, nextFn) && JS_IsFunction(ctx, fireFn) else {
            return
        }

        var rounds = 0
        while rounds < 512 {
            if interruptState.isCurrentOperationCancelled() {
                throw interruptState.isAborted() ? MarcoError.cancelled : CancellationError()
            }
            let delayVal = JS_Call(ctx, nextFn, global, 0, nil)
            if JS_IsException(delayVal) {
                let msg = extractExceptionMessage(ctx: ctx)
                if interruptState.isCurrentOperationCancelled() {
                    throw interruptState.isAborted() ? MarcoError.cancelled : CancellationError()
                }
                throw MarcoError.scriptExecutionFailed(msg)
            }
            var delayMs: Int64 = -1
            _ = JS_ToInt64(ctx, &delayMs, delayVal)
            JS_FreeValue(ctx, delayVal)

            if delayMs < 0 {
                break
            }

            if delayMs > 0 {
                let d = interruptState.currentDeadline()
                let sleepSec: TimeInterval
                if d > 0 {
                    let now = DispatchTime.now().uptimeNanoseconds
                    if now >= d {
                        throw MarcoError.scriptExecutionFailed("Script execution timed out waiting for timer")
                    }
                    let remainingSec = Double(d - now) / 1_000_000_000.0
                    sleepSec = min(Double(delayMs) / 1000.0, remainingSec)
                } else {
                    sleepSec = min(Double(delayMs), 5000.0) / 1000.0
                }
                if sleepSec > 0 && !sleepInterruptibly(seconds: sleepSec) {
                    if interruptState.isCurrentOperationCancelled() {
                        throw interruptState.isAborted() ? MarcoError.cancelled : CancellationError()
                    }
                    throw MarcoError.scriptExecutionFailed("Script execution timed out waiting for timer")
                }
            }

            if interruptState.isCurrentOperationCancelled() {
                throw interruptState.isAborted() ? MarcoError.cancelled : CancellationError()
            }

            let fireVal = JS_Call(ctx, fireFn, global, 0, nil)
            if JS_IsException(fireVal) {
                let msg = extractExceptionMessage(ctx: ctx)
                if interruptState.isCurrentOperationCancelled() {
                    throw interruptState.isAborted() ? MarcoError.cancelled : CancellationError()
                }
                throw MarcoError.scriptExecutionFailed(msg)
            }
            JS_FreeValue(ctx, fireVal)

            try drainJobs(rt: rt)
            rounds += 1
        }
    }

    private func clearAllTimers(ctx: OpaquePointer) {
        let global = JS_GetGlobalObject(ctx)
        defer { JS_FreeValue(ctx, global) }
        let clearFn = "__marcoClearAllTimers".withCString { JS_GetPropertyStr(ctx, global, $0) }
        defer { JS_FreeValue(ctx, clearFn) }
        if JS_IsFunction(ctx, clearFn) {
            let res = JS_Call(ctx, clearFn, global, 0, nil)
            if JS_IsException(res) {
                _ = extractExceptionMessage(ctx: ctx)
            } else {
                JS_FreeValue(ctx, res)
            }
        }
    }

    /// Clears host C-closure references and timer callbacks from `globalThis` before `JS_FreeContext`
    /// so no JS object retains a stale C closure or callback reference during teardown.
    private func clearHostGlobalCallbacks(ctx: OpaquePointer) {
        let global = JS_GetGlobalObject(ctx)
        defer { JS_FreeValue(ctx, global) }
        let hostBindingNames = [
            "marco_http_req",
            "__hostRequest",
            "__hostStorage",
            "__hostBase64",
            "__hostJoin",
            "__hostRandom",
            "__hostHash",
            "__hostRsaPkcs1",
            "__hostRsaPubEnc",
            "__hostZlib",
            "__hostCipher",
            "__hostParseUrl",
            "__hostReadAsset",
            "__hostReadArtifact",
            "__hostSleep",
            "__hostEncode",
            "__hostDecode",
            "__marcoClearAllTimers",
            "__marcoNextTimerDelayMs",
            "__marcoFireDueTimers",
            "__marcoInstallBoundedTimers",
            "setTimeout",
            "clearTimeout",
        ]
        for name in hostBindingNames {
            _ = name.withCString { namePtr in
                JS_SetPropertyStr(ctx, global, namePtr, cquickjs_undefined())
            }
        }
        let leftover = JS_GetException(ctx)
        JS_FreeValue(ctx, leftover)
    }

    private func resolveAndStringifyValue(
        ctx: OpaquePointer,
        rt: OpaquePointer,
        value: JSValue
    ) throws -> String {
        if JS_IsException(value) {
            let err = extractExceptionMessage(ctx: ctx)
            if interruptState.isCurrentOperationCancelled() {
                throw interruptState.isAborted() ? MarcoError.cancelled : CancellationError()
            }
            throw MarcoError.scriptExecutionFailed(err)
        }
        defer { JS_FreeValue(ctx, value) }

        try drainJobsAndTimers(ctx: ctx, rt: rt)

        if JS_IsPromise(value) {
            let state = JS_PromiseState(ctx, value)
            switch state {
            case JS_PROMISE_FULFILLED:
                let fulfilledVal = JS_PromiseResult(ctx, value)
                defer { JS_FreeValue(ctx, fulfilledVal) }
                return try convertJsValueToOutputString(ctx: ctx, value: fulfilledVal)
            case JS_PROMISE_REJECTED:
                let reasonVal = JS_PromiseResult(ctx, value)
                defer { JS_FreeValue(ctx, reasonVal) }
                let reason = jsValueToString(ctx: ctx, value: reasonVal)
                throw MarcoError.scriptExecutionFailed("Promise rejected: \(reason)")
            default:
                throw MarcoError.scriptExecutionFailed("Promise remained pending after draining microtasks")
            }
        }

        return try convertJsValueToOutputString(ctx: ctx, value: value)
    }

    private func convertJsValueToOutputString(ctx: OpaquePointer, value: JSValue) throws -> String {
        if JS_IsUndefined(value) || JS_IsNull(value) {
            return ""
        }
        if JS_IsString(value) {
            return jsValueToString(ctx: ctx, value: value)
        }
        if JS_IsObject(value) {
            let jsonVal = JS_JSONStringify(ctx, value, cquickjs_undefined(), cquickjs_undefined())
            if JS_IsException(jsonVal) {
                let err = extractExceptionMessage(ctx: ctx)
                throw MarcoError.scriptExecutionFailed(err)
            }
            defer { JS_FreeValue(ctx, jsonVal) }
            if !JS_IsUndefined(jsonVal) {
                return jsValueToString(ctx: ctx, value: jsonVal)
            }
        }
        return jsValueToString(ctx: ctx, value: value)
    }

    private func extractExceptionMessage(ctx: OpaquePointer) -> String {
        let activeRuntime = runtime
        if let rt = activeRuntime {
            JS_SetInterruptHandler(rt, nil, nil)
        }
        defer {
            let secondary = JS_GetException(ctx)
            JS_FreeValue(ctx, secondary)
            if !disposed, !interruptState.isAborted(), let rt = activeRuntime {
                let interruptOpaque = Unmanaged.passUnretained(interruptState).toOpaque()
                JS_SetInterruptHandler(rt, quickJsInterruptCallback, interruptOpaque)
            }
        }
        let exc = JS_GetException(ctx)
        defer { JS_FreeValue(ctx, exc) }
        var message = jsValueToString(ctx: ctx, value: exc)
        if JS_IsObject(exc) {
            let stackVal = "stack".withCString { JS_GetPropertyStr(ctx, exc, $0) }
            defer { JS_FreeValue(ctx, stackVal) }
            if JS_IsString(stackVal) {
                let stackStr = jsValueToString(ctx: ctx, value: stackVal)
                if !stackStr.isEmpty {
                    message += "\n\(stackStr)"
                }
            }
        }
        return message.isEmpty ? "Unknown JavaScript exception" : message
    }

    private func jsValueToString(ctx: OpaquePointer, value: JSValue) -> String {
        var len = 0
        guard let cPtr = JS_ToCStringLen2(ctx, &len, value, false) else {
            return ""
        }
        defer { JS_FreeCString(ctx, cPtr) }
        let rawBuf = UnsafeBufferPointer(start: UnsafeRawPointer(cPtr).assumingMemoryBound(to: UInt8.self), count: len)
        return String(decoding: rawBuf, as: UTF8.self)
    }

    private func newJsString(ctx: OpaquePointer, _ str: String) -> JSValue {
        let utf8 = Array(str.utf8)
        if utf8.isEmpty {
            return "".withCString { JS_NewStringLen(ctx, $0, 0) }
        }
        return utf8.withUnsafeBufferPointer { buf in
            JS_NewStringLen(ctx, UnsafeRawPointer(buf.baseAddress!).assumingMemoryBound(to: CChar.self), buf.count)
        }
    }

    private func makeJsValue(ctx: OpaquePointer, from any: Any) -> JSValue {
        if any is NSNull {
            return cquickjs_null()
        }
        if let s = any as? String {
            return newJsString(ctx: ctx, s)
        }
        if let b = any as? Bool {
            return JS_NewBool(ctx, b)
        }
        if let i = any as? Int {
            return JS_NewInt64(ctx, Int64(i))
        }
        if let d = any as? Double {
            return JS_NewFloat64(ctx, d)
        }
        if JSONSerialization.isValidJSONObject(any),
           let data = try? JSONSerialization.data(withJSONObject: any)
        {
            var bytes = Array(data)
            let len = bytes.count
            bytes.append(0)
            return bytes.withUnsafeBufferPointer { ptr in
                "<arg>".withCString { fPtr in
                    JS_ParseJSON(
                        ctx,
                        UnsafeRawPointer(ptr.baseAddress)?.assumingMemoryBound(to: CChar.self),
                        len,
                        fPtr
                    )
                }
            }
        }
        return newJsString(ctx: ctx, String(describing: any))
    }
}

private final class LockedResultBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<T, Error>?

    func store(_ value: Result<T, Error>) {
        lock.lock()
        result = value
        lock.unlock()
    }

    func load() throws -> T {
        lock.lock()
        defer { lock.unlock() }
        guard let result = result else {
            throw MarcoError.networkFailure("Empty HTTP transport result")
        }
        return try result.get()
    }
}
