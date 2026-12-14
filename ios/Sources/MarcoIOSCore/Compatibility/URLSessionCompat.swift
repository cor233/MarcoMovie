// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

private final class MarcoDataTaskCancellationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false

    func attachAndResume(_ dataTask: URLSessionDataTask) {
        lock.lock()
        let shouldCancel = cancelled
        task = dataTask
        lock.unlock()
        if shouldCancel {
            dataTask.cancel()
        } else {
            dataTask.resume()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let active = task
        lock.unlock()
        active?.cancel()
    }

    func wasCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

extension URLSession {
    /// iOS 14.0+ & macOS 13.0+ async/await replacement for URLSession async request tasks.
    /// Propagates structured Swift Task cancellation directly to the underlying `URLSessionDataTask`.
    public func marcoData(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await marcoData(for: request, onTaskCreated: nil)
    }

    /// iOS 14.0+ & macOS 13.0+ async/await replacement exposing the underlying `URLSessionDataTask`
    /// upon creation so callers (e.g. `PosterImageLoader.cancelWaiter`) can synchronously cancel
    /// stalled tasks the instant all waiters depart.
    public func marcoData(
        for request: URLRequest,
        onTaskCreated: (@Sendable (URLSessionDataTask) -> Void)?
    ) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        let box = MarcoDataTaskCancellationBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let dataTask = self.dataTask(with: request) { data, response, error in
                    if let error = error {
                        let nsError = error as NSError
                        if box.wasCancelled()
                            || (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled)
                        {
                            continuation.resume(throwing: CancellationError())
                        } else {
                            continuation.resume(throwing: error)
                        }
                        return
                    }
                    guard let response = response else {
                        continuation.resume(
                            throwing: URLError(.badServerResponse)
                        )
                        return
                    }
                    continuation.resume(returning: (data ?? Data(), response))
                }
                onTaskCreated?(dataTask)
                box.attachAndResume(dataTask)
            }
        } onCancel: {
            box.cancel()
        }
    }

    /// iOS 14.0+ & macOS 13.0+ async/await replacement for URLSession async URL fetch tasks.
    public func marcoData(from url: URL) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return try await marcoData(for: request)
    }

    /// Cancels all currently running tasks immediately via `getAllTasks` and defers
    /// `finishTasksAndInvalidate()` by `delaySeconds` (default 3.0s) so concurrent threads
    /// that already read a snapshot of this session never throw an ObjC exception by calling
    /// `dataTask(with:)` on an already-invalidated `URLSession`.
    public func marcoCancelTasksAndGracefullyInvalidate(delaySeconds: TimeInterval = 3.0) {
        getAllTasks { tasks in
            for task in tasks {
                task.cancel()
            }
        }
        let clampedDelay = max(0.05, delaySeconds)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + clampedDelay) { [self] in
            self.finishTasksAndInvalidate()
        }
    }
}

/// Thread-safe one-shot claim flag for `@Sendable` callback-to-continuation bridges.
public final class MarcoOnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    public init() {}

    public func tryClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

/// Thread-safe one-shot race gate used by `marcoWithHardTimeout` so an expired deadline
/// resumes the caller immediately without waiting for hung CFNetwork / socket / script tasks.
public final class MarcoTimeoutRaceGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var pendingResult: Result<T, Error>?
    private var resolved = false

    public init() {}

    public func install(_ continuation: CheckedContinuation<T, Error>) {
        let immediate: Result<T, Error>?
        lock.lock()
        if let pending = pendingResult {
            pendingResult = nil
            resolved = true
            immediate = pending
        } else {
            self.continuation = continuation
            immediate = nil
        }
        lock.unlock()

        if let immediate = immediate {
            continuation.resume(with: immediate)
        }
    }

    public func complete(_ result: Result<T, Error>) {
        let target: CheckedContinuation<T, Error>?
        lock.lock()
        if resolved || pendingResult != nil {
            lock.unlock()
            return
        }
        if let cont = continuation {
            continuation = nil
            resolved = true
            target = cont
        } else {
            pendingResult = result
            target = nil
        }
        lock.unlock()

        target?.resume(with: result)
    }
}

/// Unstructured hard-timeout race gate: when `seconds` elapses, immediately throws
/// `timeoutError()` and cancels `operation` asynchronously without waiting for stalled
/// child tasks (unlike structured `withThrowingTaskGroup`, which blocks until all children exit).
public func marcoWithHardTimeout<T: Sendable>(
    seconds: TimeInterval,
    timeoutError: @escaping @Sendable () -> Error,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try Task.checkCancellation()
    let clampedSeconds = max(0.05, seconds)
    let nanos = UInt64(clampedSeconds * 1_000_000_000)
    let gate = MarcoTimeoutRaceGate<T>()

    let workTask = Task<Void, Never> {
        do {
            let value = try await operation()
            gate.complete(.success(value))
        } catch {
            gate.complete(.failure(error))
        }
    }
    let timerTask = Task<Void, Never> {
        try? await Task.sleep(nanoseconds: nanos)
        if !Task.isCancelled {
            workTask.cancel()
            gate.complete(.failure(timeoutError()))
        }
    }

    defer {
        timerTask.cancel()
    }
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            gate.install(continuation)
        }
    } onCancel: {
        workTask.cancel()
        timerTask.cancel()
        gate.complete(.failure(CancellationError()))
    }
}

/// Convenience overload of `marcoWithHardTimeout` accepting a pre-constructed `Error` value directly.
public func marcoWithHardTimeout<T: Sendable>(
    seconds: TimeInterval,
    timeoutError: Error,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await marcoWithHardTimeout(
        seconds: seconds,
        timeoutError: { timeoutError },
        operation: operation
    )
}

/// Compile-time native runtime capabilities for Marco Movie iOS builds.
public enum MarcoBuildCapabilities {
    #if MARCO_HAS_CPYTHON
    public static let hasCPython: Bool = true
    #else
    public static let hasCPython: Bool = false
    #endif

    #if MARCO_HAS_CATPAW
    public static let hasCatpaw: Bool = true
    #else
    public static let hasCatpaw: Bool = false
    #endif

    #if MARCO_HAS_MPV
    public static let hasMpv: Bool = true
    #else
    public static let hasMpv: Bool = false
    #endif

    public static let hasQuickJS: Bool = true
}
