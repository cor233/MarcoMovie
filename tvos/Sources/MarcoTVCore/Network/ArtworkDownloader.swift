// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Receives compressed artwork bytes incrementally. The limit applies to the bytes
/// delivered to ImageIO, even when Content-Length is absent, compressed or incorrect.
public final class ArtworkDownloader: @unchecked Sendable {
    public static let maximumBytes = 40 * 1024 * 1024
    public typealias Redirect = @Sendable (URLRequest, HTTPURLResponse, URLRequest) -> URLRequest?

    private let responses: ArtworkResponseDelegate
    private let session: URLSession

    public init(configuration: URLSessionConfiguration, redirect: @escaping Redirect = { _, _, _ in nil }) {
        let isolated = configuration.copy() as! URLSessionConfiguration
        isolated.urlCredentialStorage = nil
        isolated.httpCookieStorage = nil
        isolated.httpShouldSetCookies = false
        isolated.httpAdditionalHeaders = nil
        isolated.urlCache = nil
        isolated.requestCachePolicy = .reloadIgnoringLocalCacheData
        let responses = ArtworkResponseDelegate(redirect: redirect)
        self.responses = responses
        self.session = URLSession(configuration: isolated, delegate: responses, delegateQueue: nil)
    }

    // CFNetwork can withhold the response delegate callback until body data arrives.
    // An idle peer that sent only headers may time out with zero buffered bytes.
    static func declaresOversize(_ http: HTTPURLResponse) -> Bool {
        let declared = http.value(forHTTPHeaderField: "Content-Length")?.trimmingCharacters(in: .whitespaces)
        let oversizedHeader = declared.map { value in
            !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) }
                && (UInt64(value) ?? .max) > UInt64(maximumBytes)
        } ?? false
        return http.expectedContentLength > Int64(maximumBytes) || oversizedHeader
    }

    deinit { session.invalidateAndCancel() }

    public func data(for request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                responses.start(task, request: request, continuation: continuation)
            }
        } onCancel: {
            self.responses.fail(task, error: CancellationError())
        }
    }
}

private final class ArtworkResponseDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class Transfer {
        let continuation: CheckedContinuation<Data, Error>
        var approvedRequest: URLRequest
        var bytes = Data()

        init(request: URLRequest, continuation: CheckedContinuation<Data, Error>) {
            approvedRequest = request
            self.continuation = continuation
        }
    }

    private let lock = NSLock()
    private var transfers: [Int: Transfer] = [:]
    private let redirect: ArtworkDownloader.Redirect

    init(redirect: @escaping ArtworkDownloader.Redirect) {
        self.redirect = redirect
    }

    func start(_ task: URLSessionDataTask, request: URLRequest, continuation: CheckedContinuation<Data, Error>) {
        lock.lock()
        guard !Task.isCancelled else {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        transfers[task.taskIdentifier] = Transfer(request: request, continuation: continuation)
        lock.unlock()
        task.resume()
    }

    func fail(_ task: URLSessionTask, error: Error) {
        lock.lock()
        let transfer = transfers.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        task.cancel()
        transfer?.continuation.resume(throwing: error)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        #if canImport(Security)
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        #endif
        completionHandler(.cancelAuthenticationChallenge, nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        lock.lock()
        let transfer = transfers[task.taskIdentifier]
        let next = transfer.flatMap { redirect($0.approvedRequest, response, request) }
        if let next { transfer?.approvedRequest = next }
        lock.unlock()
        completionHandler(next)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            fail(dataTask, error: URLError(.badServerResponse))
            completionHandler(.cancel)
            return
        }
        if ArtworkDownloader.declaresOversize(http) {
            fail(dataTask, error: URLError(.dataLengthExceedsMaximum))
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard let transfer = transfers[dataTask.taskIdentifier] else {
            lock.unlock()
            return
        }
        guard data.count <= ArtworkDownloader.maximumBytes - transfer.bytes.count else {
            lock.unlock()
            fail(dataTask, error: URLError(.dataLengthExceedsMaximum))
            return
        }
        transfer.bytes.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let transfer = transfers.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let transfer else { return }
        if let error { transfer.continuation.resume(throwing: error) }
        else { transfer.continuation.resume(returning: transfer.bytes) }
    }
}
