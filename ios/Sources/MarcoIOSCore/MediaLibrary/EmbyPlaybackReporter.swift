// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Serialized, latest-wins Emby / Jellyfin playback progress reporter.
///
/// Reports `/Sessions/Playing`, `/Sessions/Playing/Progress` (throttled to 10s intervals
/// for `TimeUpdate` while immediately flushing `Pause` / `Unpause` / `Seek`), and
/// `/Sessions/Playing/Stopped` with `PositionTicks = max(0, positionMs) * 10_000`.
/// Network or server failures are swallowed so telemetry never interrupts local playback.
public actor EmbyPlaybackReporter {
    public let metadata: EmbyPlaybackSessionMetadata
    private let session: URLSession
    private let minProgressIntervalMs: Int64
    private var started = false
    private var stopped = false
    private var lastSentUptimeMs: Int64 = -100_000
    private var lastPositionMs: Int64 = 0
    private var lastPaused: Bool = false
    private var pendingPayload: [String: Any]?
    private var isDraining = false

    public init(
        metadata: EmbyPlaybackSessionMetadata,
        session: URLSession? = nil,
        minProgressIntervalMs: Int64 = 10_000
    ) {
        self.metadata = metadata
        self.session = ExternalMediaLibraryDispatcher.sessionFor(
            allowInvalidCert: metadata.allowInvalidCert,
            fallback: session
        )
        self.minProgressIntervalMs = max(0, minProgressIntervalMs)
    }

    public func reportStart(positionMs: Int64 = 0, isPaused: Bool = false) async {
        guard !stopped, isValidMetadata else { return }
        lastPositionMs = max(0, positionMs)
        lastPaused = isPaused
        lastSentUptimeMs = Self.monotonicMillis()
        enqueue(buildPayload(positionMs: lastPositionMs, isPaused: isPaused, eventName: nil, isStop: false))
        await drainIfNeeded()
    }

    public func reportProgress(
        positionMs: Int64,
        isPaused: Bool,
        eventName: String = "TimeUpdate",
        force: Bool = false
    ) async {
        guard !stopped, isValidMetadata else { return }
        let clampedPos = max(0, positionMs)
        let pauseChanged = (isPaused != lastPaused)
        lastPositionMs = clampedPos
        lastPaused = isPaused

        let now = Self.monotonicMillis()
        let isImmediateEvent = force || pauseChanged || eventName == "Seek" || eventName == "Unpause" || eventName == "Pause"
        if !isImmediateEvent && started && (now - lastSentUptimeMs) < minProgressIntervalMs {
            return
        }
        lastSentUptimeMs = now
        let resolvedEvent = pauseChanged ? (isPaused ? "Pause" : "Unpause") : eventName
        enqueue(buildPayload(positionMs: clampedPos, isPaused: isPaused, eventName: resolvedEvent, isStop: false))
        await drainIfNeeded()
    }

    public func reportStop(positionMs: Int64? = nil) async {
        guard !stopped, isValidMetadata else { return }
        stopped = true
        let finalPos = max(0, positionMs ?? lastPositionMs)
        lastPositionMs = finalPos
        enqueue(buildPayload(positionMs: finalPos, isPaused: lastPaused, eventName: nil, isStop: true))
        await drainIfNeeded()
    }

    private var isValidMetadata: Bool {
        !metadata.baseUrl.isEmpty && !metadata.itemId.isEmpty && !metadata.playSessionId.isEmpty
    }

    private func buildPayload(
        positionMs: Int64,
        isPaused: Bool,
        eventName: String?,
        isStop: Bool
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "ItemId": metadata.itemId,
            "MediaSourceId": metadata.mediaSourceId.isEmpty ? metadata.itemId : metadata.mediaSourceId,
            "PlaySessionId": metadata.playSessionId,
            "PlayMethod": metadata.playMethod.isEmpty ? "DirectStream" : metadata.playMethod,
            "CanSeek": metadata.canSeek,
            "PositionTicks": max(0, positionMs) * 10_000,
            "IsPaused": isPaused,
            "_stop": isStop,
        ]
        if let eventName = eventName, !eventName.isEmpty {
            payload["EventName"] = eventName
        }
        return payload
    }

    private func enqueue(_ payload: [String: Any]) {
        pendingPayload = payload
    }

    private func drainIfNeeded() async {
        guard !isDraining else { return }
        isDraining = true
        defer { isDraining = false }

        while var next = pendingPayload {
            pendingPayload = nil
            let isStop = (next.removeValue(forKey: "_stop") as? Bool) ?? false
            let path: String
            if isStop {
                path = "/Sessions/Playing/Stopped"
            } else if started {
                path = "/Sessions/Playing/Progress"
            } else {
                path = "/Sessions/Playing"
            }
            let sent = await postSessionEvent(path: path, body: next)
            if sent && !isStop {
                started = true
            }
        }
    }

    private func postSessionEvent(path: String, body: [String: Any]) async -> Bool {
        let cleanBase = metadata.baseUrl.hasSuffix("/")
            ? String(metadata.baseUrl.dropLast())
            : metadata.baseUrl
        guard let url = URL(string: "\(cleanBase)\(path)") else { return false }
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return false }

        let authHeader = ExternalMediaLibraryDispatcher.embyAuthorizationHeader(
            deviceId: metadata.deviceId,
            token: metadata.accessToken
        )
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(authHeader, forHTTPHeaderField: "X-Emby-Authorization")
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        if !metadata.accessToken.isEmpty {
            req.setValue(metadata.accessToken, forHTTPHeaderField: "X-Emby-Token")
        }

        do {
            let (_, resp) = try await session.marcoData(for: req)
            if let http = resp as? HTTPURLResponse {
                return (200...299).contains(http.statusCode)
            }
            return true
        } catch {
            return false
        }
    }

    private static func monotonicMillis() -> Int64 {
        Int64(ProcessInfo.processInfo.systemUptime * 1000.0)
    }
}
