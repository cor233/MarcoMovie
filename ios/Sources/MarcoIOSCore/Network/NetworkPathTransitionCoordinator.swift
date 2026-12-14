// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CFNetwork
import Darwin
import Foundation
import Network

public extension Notification.Name {
    /// Posted whenever `NetworkPathTransitionCoordinator` detects a VPN tunnel toggle,
    /// system proxy change, network interface switch, or connectivity restoration.
    static let marcoNetworkEnvironmentDidChange = Notification.Name("MarcoNetworkEnvironmentDidChange")
}

/// Classifies the observed network/VPN transition so downstream HTTP pools, caches,
/// and UI layers can react with sub-10ms precision.
public enum NetworkTransitionKind: String, Sendable, Equatable {
    case vpnTurnedOff
    case vpnTurnedOn
    case interfaceChanged
    case proxyChanged
    case connectivityRestored
}

/// Pure-value representation of a single `getifaddrs` address record for deterministic sampling & testing.
public struct InterfaceAddressRecord: Equatable, Sendable {
    public let name: String
    public let flags: UInt32
    public let family: Int32
    public let address: String

    public init(name: String, flags: UInt32, family: Int32, address: String) {
        self.name = name
        self.flags = flags
        self.family = family
        self.address = address
    }
}

/// Snapshot of active tunnel interfaces, primary network interfaces, and system proxy settings.
public struct NetworkEnvironmentSnapshot: Equatable, Sendable {
    public let isSatisfied: Bool
    public let activeTunnelInterfaces: [String]
    public let primaryInterfaceNames: [String]
    public let proxyFingerprint: String
    public let hasActiveSystemProxy: Bool

    public var isVpnOrProxyActive: Bool {
        !activeTunnelInterfaces.isEmpty || hasActiveSystemProxy
    }

    public init(
        isSatisfied: Bool = true,
        activeTunnelInterfaces: [String] = [],
        primaryInterfaceNames: [String] = [],
        proxyFingerprint: String = "none",
        hasActiveSystemProxy: Bool = false
    ) {
        self.isSatisfied = isSatisfied
        self.activeTunnelInterfaces = activeTunnelInterfaces.sorted()
        self.primaryInterfaceNames = primaryInterfaceNames.sorted()
        self.proxyFingerprint = proxyFingerprint
        self.hasActiveSystemProxy = hasActiveSystemProxy
    }
}

/// Immutable transition event emitted on every monotonically advancing `networkGeneration`.
public struct NetworkEnvironmentTransitionEvent: Equatable, Sendable {
    public let generation: UInt64
    public let kind: NetworkTransitionKind
    public let previous: NetworkEnvironmentSnapshot
    public let current: NetworkEnvironmentSnapshot
    public let trigger: String

    public init(
        generation: UInt64,
        kind: NetworkTransitionKind,
        previous: NetworkEnvironmentSnapshot,
        current: NetworkEnvironmentSnapshot,
        trigger: String
    ) {
        self.generation = generation
        self.kind = kind
        self.previous = previous
        self.current = current
        self.trigger = trigger
    }
}

/// Global VPN tunnel, system proxy, and network interface hot-switch coordinator.
///
/// Key properties:
/// - Remains strictly UIKit-free (`MarcoIOSCore` macOS + iOS 14+ compatibility) while
///   observing `UIApplicationWillEnterForegroundNotification` and
///   `UIApplicationDidBecomeActiveNotification` by exact Foundation notification names for 0ms
///   foreground sampling.
/// - Combines `NWPathMonitor`, real-time `getifaddrs` tunnel enumeration (`utun*` / `ipsec*` /
///   `ppp*` / `tun*` / `tap*`, filtering out iOS system link-local-only `fe80::` `utun` interfaces),
///   and `CFNetworkCopySystemProxySettings()` proxy fingerprinting.
/// - Synchronously invokes registered low-level pool rotation hooks (`<10ms`) before posting
///   `.marcoNetworkEnvironmentDidChange` so every UI reload already hits fresh `URLSession` pools.
public final class NetworkPathTransitionCoordinator: @unchecked Sendable {
    public typealias TransitionHandler = @Sendable (NetworkEnvironmentTransitionEvent) -> Void

    public static let shared = NetworkPathTransitionCoordinator(enableSystemMonitor: true)

    private static let willEnterForegroundNotificationName = Notification.Name("UIApplicationWillEnterForegroundNotification")
    private static let didBecomeActiveNotificationName = Notification.Name("UIApplicationDidBecomeActiveNotification")

    private let enableSystemMonitor: Bool
    private let customSnapshotProvider: (@Sendable () -> NetworkEnvironmentSnapshot)?
    private let monitorQueue = DispatchQueue(
        label: "com.pilipala.marcoMovie.network-transition",
        qos: .userInitiated
    )

    private let lock = NSLock()
    private var pathMonitor: NWPathMonitor?
    private var monitoringStarted = false
    private var notificationTokens: [NSObjectProtocol] = []
    private var lastKnownPathSatisfied: Bool = true
    private var lastKnownPrimaryInterfaces: [String] = []
    private var lastSnapshot: NetworkEnvironmentSnapshot?
    private var forcedSnapshotOverride: NetworkEnvironmentSnapshot?
    private var generationCounter: UInt64 = 0
    private var handlers: [(id: UUID, callback: TransitionHandler)] = []

    public init(
        enableSystemMonitor: Bool = true,
        snapshotProvider: (@Sendable () -> NetworkEnvironmentSnapshot)? = nil
    ) {
        self.enableSystemMonitor = enableSystemMonitor
        self.customSnapshotProvider = snapshotProvider
    }

    deinit {
        stopMonitoring()
    }

    // MARK: - Live State Accessors

    public var networkGeneration: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return generationCounter
    }

    public var currentSnapshot: NetworkEnvironmentSnapshot {
        lock.lock()
        if let forced = forcedSnapshotOverride {
            lock.unlock()
            return forced
        }
        if let cached = lastSnapshot {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let sampled = captureSnapshot(path: nil)
        lock.lock()
        if lastSnapshot == nil && forcedSnapshotOverride == nil {
            lastSnapshot = sampled
        }
        let resolved = forcedSnapshotOverride ?? lastSnapshot ?? sampled
        lock.unlock()
        return resolved
    }

    public var isVpnOrProxyActive: Bool {
        currentSnapshot.isVpnOrProxyActive
    }

    // MARK: - Monitoring Lifecycle

    /// Idempotently activates continuous `NWPathMonitor` tracking and 0ms foreground/active sampling.
    public func startMonitoring() {
        lock.lock()
        if monitoringStarted {
            lock.unlock()
            return
        }
        monitoringStarted = true
        let needsBaseline = (lastSnapshot == nil && forcedSnapshotOverride == nil)
        lock.unlock()

        if needsBaseline {
            let baseline = captureSnapshot(path: nil)
            lock.lock()
            if lastSnapshot == nil && forcedSnapshotOverride == nil {
                lastSnapshot = baseline
            }
            lock.unlock()
        }

        guard enableSystemMonitor else { return }

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            self?.handlePathUpdate(path)
        }

        let nc = NotificationCenter.default
        let fgToken = nc.addObserver(
            forName: Self.willEnterForegroundNotificationName,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.sampleNow(trigger: "willEnterForeground")
        }
        let activeToken = nc.addObserver(
            forName: Self.didBecomeActiveNotificationName,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.sampleNow(trigger: "didBecomeActive")
        }

        lock.lock()
        pathMonitor = monitor
        notificationTokens = [fgToken, activeToken]
        lock.unlock()

        monitor.start(queue: monitorQueue)
    }

    public func stopMonitoring() {
        lock.lock()
        let monitor = pathMonitor
        let tokens = notificationTokens
        pathMonitor = nil
        notificationTokens.removeAll()
        monitoringStarted = false
        lock.unlock()

        monitor?.cancel()
        let nc = NotificationCenter.default
        for token in tokens {
            nc.removeObserver(token)
        }
    }

    // MARK: - Low-Level Synchronous Hook Registration

    @discardableResult
    public func registerTransitionHandler(_ handler: @escaping TransitionHandler) -> UUID {
        let id = UUID()
        lock.lock()
        handlers.append((id: id, callback: handler))
        lock.unlock()
        return id
    }

    public func unregisterTransitionHandler(_ id: UUID) {
        lock.lock()
        handlers.removeAll { $0.id == id }
        lock.unlock()
    }

    // MARK: - Active Sampling & Transition Evaluation

    /// Performs an immediate 0ms active sample of tunnel interfaces + system proxy settings
    /// and emits a transition event if the network environment changed.
    @discardableResult
    public func sampleNow(trigger: String = "manual") -> NetworkEnvironmentTransitionEvent? {
        lock.lock()
        let isForced = (forcedSnapshotOverride != nil)
        lock.unlock()
        if isForced {
            return nil
        }
        let next = captureSnapshot(path: nil)
        return evaluateAndCommit(nextSnapshot: next, trigger: trigger)
    }

    private func handlePathUpdate(_ path: NWPath) {
        let satisfied = (path.status == .satisfied)
        let primaries = Self.extractPrimaryInterfaceNames(from: path)

        lock.lock()
        lastKnownPathSatisfied = satisfied
        lastKnownPrimaryInterfaces = primaries
        let isForced = (forcedSnapshotOverride != nil)
        lock.unlock()

        if isForced {
            return
        }
        let next = captureSnapshot(path: path)
        _ = evaluateAndCommit(nextSnapshot: next, trigger: "nwpath")
    }

    private func captureSnapshot(path: NWPath?) -> NetworkEnvironmentSnapshot {
        if let provider = customSnapshotProvider {
            return provider()
        }

        let satisfied: Bool
        let primaries: [String]
        if let path = path {
            satisfied = (path.status == .satisfied)
            primaries = Self.extractPrimaryInterfaceNames(from: path)
        } else {
            lock.lock()
            satisfied = lastKnownPathSatisfied
            primaries = lastKnownPrimaryInterfaces
            lock.unlock()
        }

        let proxyInfo = Self.readSystemProxySettings()
        let records = Self.sampleInterfaceAddressRecords()
        let activeTunnels = Self.classifyActiveTunnelInterfaces(
            records: records,
            scopedProxyInterfaceNames: proxyInfo.scopedInterfaces
        )

        return NetworkEnvironmentSnapshot(
            isSatisfied: satisfied,
            activeTunnelInterfaces: activeTunnels,
            primaryInterfaceNames: primaries,
            proxyFingerprint: proxyInfo.fingerprint,
            hasActiveSystemProxy: proxyInfo.hasActiveProxy
        )
    }

    @discardableResult
    private func evaluateAndCommit(
        nextSnapshot: NetworkEnvironmentSnapshot,
        trigger: String
    ) -> NetworkEnvironmentTransitionEvent? {
        var eventToEmit: NetworkEnvironmentTransitionEvent?
        var handlersSnapshot: [TransitionHandler] = []

        lock.lock()
        guard let previous = lastSnapshot else {
            lastSnapshot = nextSnapshot
            lock.unlock()
            return nil
        }

        if let kind = Self.classifyTransition(from: previous, to: nextSnapshot) {
            generationCounter &+= 1
            let generation = generationCounter
            lastSnapshot = nextSnapshot
            eventToEmit = NetworkEnvironmentTransitionEvent(
                generation: generation,
                kind: kind,
                previous: previous,
                current: nextSnapshot,
                trigger: trigger
            )
            handlersSnapshot = handlers.map(\.callback)
        } else if previous != nextSnapshot {
            lastSnapshot = nextSnapshot
        }
        lock.unlock()

        guard let event = eventToEmit else {
            return nil
        }

        // Flush shared DoH cache first on global coordinator so subsequent retries resolve fresh IPs.
        if self === Self.shared {
            DohResolver.shared.clearCache()
        }

        for callback in handlersSnapshot {
            callback(event)
        }

        let postOnMain: @Sendable () -> Void = { [weak self] in
            guard let self = self else { return }
            NotificationCenter.default.post(
                name: .marcoNetworkEnvironmentDidChange,
                object: self,
                userInfo: [
                    "event": event,
                    "generation": event.generation,
                    "kind": event.kind.rawValue,
                    "trigger": event.trigger,
                ]
            )
        }
        if Thread.isMainThread {
            postOnMain()
        } else {
            DispatchQueue.main.async(execute: postOnMain)
        }
        return event
    }

    // MARK: - Testing Helpers

    /// Resets baseline state for deterministic unit/simulator tests without broadcasting a transition.
    public func resetForTesting(
        initialSnapshot: NetworkEnvironmentSnapshot? = nil,
        resetGeneration: Bool = false
    ) {
        lock.lock()
        if let initial = initialSnapshot {
            lastSnapshot = initial
            forcedSnapshotOverride = initial
            lastKnownPathSatisfied = initial.isSatisfied
            lastKnownPrimaryInterfaces = initial.primaryInterfaceNames
        } else {
            lastSnapshot = nil
            forcedSnapshotOverride = nil
            lastKnownPathSatisfied = true
            lastKnownPrimaryInterfaces = []
        }
        if resetGeneration {
            generationCounter = 0
        }
        lock.unlock()
    }

    /// Simulates a deterministic network/VPN transition (e.g. VPN ON -> VPN OFF) and fires
    /// all synchronous pool-rotation hooks + `.marcoNetworkEnvironmentDidChange`.
    @discardableResult
    public func simulateTransitionForTesting(
        to snapshot: NetworkEnvironmentSnapshot,
        trigger: String = "test"
    ) -> NetworkEnvironmentTransitionEvent? {
        lock.lock()
        forcedSnapshotOverride = snapshot
        lastKnownPathSatisfied = snapshot.isSatisfied
        lastKnownPrimaryInterfaces = snapshot.primaryInterfaceNames
        if lastSnapshot == nil {
            lastSnapshot = snapshot
            lock.unlock()
            return nil
        }
        lock.unlock()
        return evaluateAndCommit(nextSnapshot: snapshot, trigger: trigger)
    }

    /// Clears any test snapshot override and restores live `getifaddrs` / `NWPathMonitor` sampling.
    public func restoreLiveSamplingForTesting() {
        lock.lock()
        forcedSnapshotOverride = nil
        lastSnapshot = nil
        lock.unlock()
    }

    // MARK: - Classification & Low-Level Sampling Helpers

    public static func classifyTransition(
        from previous: NetworkEnvironmentSnapshot,
        to current: NetworkEnvironmentSnapshot
    ) -> NetworkTransitionKind? {
        if previous == current {
            return nil
        }
        if previous.isVpnOrProxyActive && !current.isVpnOrProxyActive {
            return .vpnTurnedOff
        }
        if !previous.isVpnOrProxyActive && current.isVpnOrProxyActive {
            return .vpnTurnedOn
        }
        if previous.activeTunnelInterfaces != current.activeTunnelInterfaces {
            return current.activeTunnelInterfaces.isEmpty ? .vpnTurnedOff : .interfaceChanged
        }
        if previous.proxyFingerprint != current.proxyFingerprint {
            return .proxyChanged
        }
        if !previous.isSatisfied && current.isSatisfied {
            return .connectivityRestored
        }
        if previous.primaryInterfaceNames != current.primaryInterfaceNames
            && !previous.primaryInterfaceNames.isEmpty
            && !current.primaryInterfaceNames.isEmpty
        {
            return .interfaceChanged
        }
        return nil
    }

    public static func isTunnelInterfaceName(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        return lower.hasPrefix("utun")
            || lower.hasPrefix("ipsec")
            || lower.hasPrefix("ppp")
            || lower.hasPrefix("tun")
            || lower.hasPrefix("tap")
    }

    /// Filters `getifaddrs` interface records for active `IFF_UP` VPN tunnels (`utun*`, `ipsec*`,
    /// `ppp*`, `tun*`, `tap*`), ignoring iOS's built-in link-local-only (`fe80::`) system `utun`
    /// interfaces unless explicitly bound in `CFNetworkCopySystemProxySettings()["__SCOPED__"]`.
    public static func classifyActiveTunnelInterfaces(
        records: [InterfaceAddressRecord],
        scopedProxyInterfaceNames: Set<String> = []
    ) -> [String] {
        var active = Set<String>()
        var upTunnelNames = Set<String>()

        for record in records {
            let name = record.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isTunnelInterfaceName(name) else { continue }
            guard (record.flags & UInt32(IFF_UP)) != 0 else { continue }
            upTunnelNames.insert(name)

            if record.family == AF_INET {
                let addr = record.address.trimmingCharacters(in: .whitespacesAndNewlines)
                if !addr.isEmpty && addr != "0.0.0.0" && !addr.hasPrefix("127.") {
                    active.insert(name)
                }
            } else if record.family == AF_INET6 {
                let addr = record.address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let isLinkLocal = addr.hasPrefix("fe8")
                    || addr.hasPrefix("fe9")
                    || addr.hasPrefix("fea")
                    || addr.hasPrefix("feb")
                if !addr.isEmpty && addr != "::" && addr != "::1" && !isLinkLocal {
                    active.insert(name)
                }
            }
        }

        for scopedName in scopedProxyInterfaceNames where isTunnelInterfaceName(scopedName) {
            if upTunnelNames.contains(scopedName) || records.isEmpty {
                active.insert(scopedName)
            }
        }

        return active.sorted()
    }

    /// Enumerates live kernel network interfaces via `getifaddrs`.
    public static func sampleInterfaceAddressRecords() -> [InterfaceAddressRecord] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return []
        }
        defer { freeifaddrs(firstAddr) }

        var records: [InterfaceAddressRecord] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            let ifa = current.pointee
            guard let namePtr = ifa.ifa_name else {
                cursor = ifa.ifa_next
                continue
            }
            let name = String(cString: namePtr)
            let flags = ifa.ifa_flags
            var family: Int32 = 0
            var address = ""

            if let addrPtr = ifa.ifa_addr {
                family = Int32(addrPtr.pointee.sa_family)
                if family == AF_INET {
                    var sin = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                        address = String(cString: buf)
                    }
                } else if family == AF_INET6 {
                    var sin6 = addrPtr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
                    var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                    if inet_ntop(AF_INET6, &sin6.sin6_addr, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                        address = String(cString: buf)
                    }
                }
            }

            records.append(
                InterfaceAddressRecord(
                    name: name,
                    flags: flags,
                    family: family,
                    address: address
                )
            )
            cursor = ifa.ifa_next
        }
        return records
    }

    /// Samples current `CFNetworkCopySystemProxySettings()` using SDK-safe string keys
    /// (compatible across iOS 14–26, iOS Simulator, and macOS 13+).
    public static func readSystemProxySettings() -> (
        fingerprint: String,
        hasActiveProxy: Bool,
        scopedInterfaces: Set<String>
    ) {
        guard let unmanaged = CFNetworkCopySystemProxySettings() else {
            return ("none", false, [])
        }
        let dict = unmanaged.takeRetainedValue() as? [String: Any]
        return parseSystemProxySettings(dict)
    }

    /// Parses a `CFNetworkCopySystemProxySettings()` dictionary into a canonical proxy fingerprint.
    public static func parseSystemProxySettings(_ raw: [String: Any]?) -> (
        fingerprint: String,
        hasActiveProxy: Bool,
        scopedInterfaces: Set<String>
    ) {
        guard let dict = raw else {
            return ("none", false, [])
        }

        var parts: [String] = []
        var hasProxy = false
        var scopedInterfaces = Set<String>()

        func inspectScope(_ scopeDict: [String: Any], prefix: String) {
            if intFlag(scopeDict["HTTPEnable"]) != 0,
               let host = trimmedString(scopeDict["HTTPProxy"]), !host.isEmpty
            {
                let port = intFlag(scopeDict["HTTPPort"])
                parts.append("\(prefix)http=\(host):\(port)")
                hasProxy = true
            }
            if intFlag(scopeDict["HTTPSEnable"]) != 0,
               let host = trimmedString(scopeDict["HTTPSProxy"]), !host.isEmpty
            {
                let port = intFlag(scopeDict["HTTPSPort"])
                parts.append("\(prefix)https=\(host):\(port)")
                hasProxy = true
            }
            if intFlag(scopeDict["SOCKSEnable"]) != 0,
               let host = trimmedString(scopeDict["SOCKSProxy"]), !host.isEmpty
            {
                let port = intFlag(scopeDict["SOCKSPort"])
                parts.append("\(prefix)socks=\(host):\(port)")
                hasProxy = true
            }
            if intFlag(scopeDict["ProxyAutoConfigEnable"]) != 0,
               let pacUrl = trimmedString(scopeDict["ProxyAutoConfigURLString"]), !pacUrl.isEmpty
            {
                parts.append("\(prefix)pac=\(pacUrl)")
                hasProxy = true
            }
        }

        inspectScope(dict, prefix: "")

        if let scoped = dict["__SCOPED__"] as? [String: Any] {
            for ifaceName in scoped.keys.sorted() {
                scopedInterfaces.insert(ifaceName)
                if let subDict = scoped[ifaceName] as? [String: Any] {
                    inspectScope(subDict, prefix: "\(ifaceName):")
                }
            }
        }

        let uniqueSorted = Array(Set(parts)).sorted()
        let fingerprint = uniqueSorted.isEmpty ? "none" : uniqueSorted.joined(separator: "|")
        return (fingerprint, hasProxy, scopedInterfaces)
    }

    private static func extractPrimaryInterfaceNames(from path: NWPath) -> [String] {
        path.availableInterfaces
            .filter { !isTunnelInterfaceName($0.name) }
            .map { "\($0.name):\($0.type)" }
            .sorted()
    }

    private static func intFlag(_ value: Any?) -> Int {
        if let n = value as? NSNumber { return n.intValue }
        if let b = value as? Bool { return b ? 1 : 0 }
        if let s = value as? String, let parsed = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        return 0
    }

    private static func trimmedString(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
