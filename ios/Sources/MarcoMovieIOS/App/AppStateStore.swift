// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Central App State Coordinator, 5-Tap Privacy Guard & Ed25519 AI Lab Verifier

import CryptoKit
import Foundation
import MarcoIOSCore
import UIKit

// MARK: - State Broadcast Notifications

public extension Notification.Name {
    static let marcoStateDidChange = Notification.Name("com.pilipala.marcoMovie.stateDidChange")
    static let marcoSiteDidChange = Notification.Name("com.pilipala.marcoMovie.siteDidChange")
    static let marcoPrivacyDidChange = Notification.Name("com.pilipala.marcoMovie.privacyDidChange")
    static let marcoThemeDidChange = Notification.Name("com.pilipala.marcoMovie.themeDidChange")
    static let marcoDownloadsDidChange = Notification.Name("com.pilipala.marcoMovie.downloadsDidChange")
    static let marcoDockVisibilityDidChange = Notification.Name("com.pilipala.marcoMovie.dockVisibilityDidChange")
}

// MARK: - Shared Mounted Media Library Model (Home / Mine / Settings)

public enum MountedMediaLibraryEntry: Hashable {
    case emby(EmbyAccount)
    case mediaAccount(MediaLibraryAccount)
    case netdisk(NetdiskProvider)

    public var stableId: String {
        switch self {
        case .emby(let acc): return "emby:\(acc.key)"
        case .mediaAccount(let acc): return "media:\(acc.kind.rawValue):\(acc.key)"
        case .netdisk(let provider): return "netdisk:\(provider.rawValue)"
        }
    }

    public var displayTitle: String {
        switch self {
        case .emby(let acc):
            let name = acc.label.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "Emby" : name
        case .mediaAccount(let acc):
            let name = acc.label.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? acc.kind.displayName : name
        case .netdisk(let provider):
            return provider.displayName
        }
    }

    public var protocolBadge: String {
        switch self {
        case .emby: return "Emby"
        case .mediaAccount(let acc):
            switch acc.kind {
            case .emby: return "Emby"
            case .jellyfin: return "Jellyfin"
            case .plex: return "Plex"
            case .webdav: return "WebDAV"
            case .alist: return "AList"
            case .smb2: return "SMB2"
            case .local: return acc.extra["mode"] == "files" ? "本机影视" : "本机目录"
            case .personalCloud: return "网盘目录"
            }
        case .netdisk: return "个人网盘"
        }
    }

    public var brandIcon: MarcoResourceBrandIcon {
        switch self {
        case .emby: return .emby
        case .mediaAccount(let acc):
            switch acc.kind {
            case .emby: return .emby
            case .jellyfin: return .jellyfin
            case .plex: return .plex
            case .webdav: return .webdav
            case .alist: return .alist
            case .smb2: return .smb
            case .local: return .localDevice
            case .personalCloud:
                if let raw = acc.extra["provider"], let p = NetdiskProvider.fromKey(raw) {
                    return MarcoResourceBrandIcon.from(provider: p)
                }
                return .localDevice
            }
        case .netdisk(let provider):
            return MarcoResourceBrandIcon.from(provider: provider)
        }
    }
}

// MARK: - Ed25519 AI Lab Passcode Verifier (MMAILAB1)

public struct AiLabPasscodeClaims: Equatable, Sendable {
    public let rawToken: String
    public let subject: String
    public let platform: String
    public let expiresAtUnix: Int64?
    public let experimentalOAuth: Bool

    public var isExpired: Bool {
        guard let exp = expiresAtUnix, exp > 0 else { return false }
        return Int64(Date().timeIntervalSince1970) > exp
    }
}

private enum AppAiLabPasscodeHelper {
    static let keychainAccount = "marco_ai_lab_token_v1"

    static func verify(_ rawInput: String) -> Result<AiLabPasscodeClaims, MarcoError> {
        let result = MarcoIOSCore.AiLabPasscodeVerifier.verify(rawInput, targetPlatform: "ios")
        guard result.isValid, let payload = result.payload else {
            return .failure(.invalidFormat(result.messageZh))
        }
        let exp: Int64? = payload.expiresAtEpochSec > 0 ? payload.expiresAtEpochSec : nil
        let claims = AiLabPasscodeClaims(
            rawToken: result.canonicalToken,
            subject: payload.tag.isEmpty ? "AI Lab Member" : payload.tag,
            platform: payload.platform.isEmpty ? "ios" : payload.platform,
            expiresAtUnix: exp,
            experimentalOAuth: payload.experimentalOAuth
        )
        return .success(claims)
    }
}

// MARK: - Selectable Depot / Subscription Option (Cross-Depot Aggregation Contract)

public typealias SelectableDepotOption = AppStateStore.SelectableDepotOption

// MARK: - Central Application State Store

@MainActor
public final class AppStateStore {
    public struct SelectableDepotOption: Equatable, Sendable {
        public let id: String
        public let title: String
        public let subscriptionId: String
        public let subscription: SubscriptionEntry
        public let depot: CmsDepot?
        public let isActive: Bool

        public init(
            id: String,
            title: String,
            subscriptionId: String,
            subscription: SubscriptionEntry,
            depot: CmsDepot?,
            isActive: Bool
        ) {
            self.id = id
            self.title = title
            self.subscriptionId = subscriptionId
            self.subscription = subscription
            self.depot = depot
            self.isActive = isActive
        }
    }

    public static let shared = AppStateStore()

    public let storage: IOSStorageManager
    public let cmsClient: CmsClient
    public let webDavSync: WebDavSyncService
    public private(set) var lanServer: LanConfigServer
    public let danmuService: DanmuService
    public let downloadManager: DownloadManager
    public let castService: CastService
    public let aiService: AiService
    public let appUpdateService: AppUpdateService
    public let netdiskService: NetdiskService
    public let personalNetdiskLibrary: PersonalNetdiskLibrary
    public let headerProxy: LocalHeaderProxyServer
    public let rangeProxy: NetdiskRangeProxyServer

    public private(set) var lastMigrationReport: LegacyMigrationReport?
    public private(set) var config: CmsConfig = CmsConfig()
    public private(set) var activeSite: CmsSite?
    public private(set) var isPrivacySpaceUnlocked: Bool = false
    /// Cached home videos for the currently active site so Search zero-state (`本源热播`) renders immediately.
    public var activeSiteHomeVideos: [CmsVideo] = []
    #if DEBUG || targetEnvironment(simulator)
    public var isSimulatorDemoMode: Bool = false
    #else
    public var isSimulatorDemoMode: Bool {
        get { false }
        set {}
    }
    #endif
    public private(set) var cachedAiLabClaims: AiLabPasscodeClaims?
    public private(set) var latestDownloadProgress: [String: DownloadProgressEvent] = [:]

    /// Optional biometric unlock preference stored in `UserDefaults`.
    private static let biometricEnabledDefaultsKey = "marco_ios_privacy_biometric_enabled"
    public static let logoTapWindowSeconds: TimeInterval = 1.8
    public static let requiredLogoTaps = 5

    private var logoTapTimestamps: [TimeInterval] = []
    private var autoSyncTask: Task<Void, Never>?
    private var isAutoSyncRunning = false
    private var cachedDepotSwitchByKey: [String: (resolved: ResolvedSubscriptionInput, sites: [CmsSite])] = [:]

    private init() {
        let storage = IOSStorageManager.shared
        self.storage = storage
        self.cmsClient = CmsClient()
        self.webDavSync = WebDavSyncService(storage: storage)
        self.lanServer = LanConfigServer(
            storage: storage,
            syncService: self.webDavSync,
            cmsClient: self.cmsClient
        )
        self.danmuService = DanmuService()
        self.castService = CastService()
        self.aiService = AiService(storage: storage)
        self.appUpdateService = AppUpdateService()
        self.netdiskService = NetdiskService()
        self.personalNetdiskLibrary = PersonalNetdiskLibrary(storage: storage)
        self.headerProxy = LocalHeaderProxyServer()
        self.rangeProxy = NetdiskRangeProxyServer()
        self.downloadManager = DownloadManager(storage: storage)

        bootstrap()
    }

    // MARK: - Bootstrapping & Lifecycle

    private func bootstrap() {
        // 1. Wire WKWebView headless media sniffer into CmsClient for web-sniff play URLs.
        cmsClient.setWebSniffer { url, headers, rules, ads, timeoutMs in
            let mappedRules: [WebSniffRule] = rules.map { rule in
                WebSniffRule(
                    hosts: rule.hosts,
                    regex: rule.regex,
                    exclude: rule.exclude,
                    clickScript: rule.combinedClickScript
                )
            }
            guard let sniffed = await HeadlessMediaWebSniffer.sniff(
                urlString: url,
                headers: headers,
                timeoutMs: timeoutMs,
                rules: mappedRules,
                ads: ads
            ) else {
                return nil
            }
            return (url: sniffed.url, headers: sniffed.headers)
        }

        // 2. Run idempotent zero-loss Flutter v0.8.7 migration on first native launch.
        lastMigrationReport = LegacyFlutterMigrator.migrateIfNeeded(into: storage)

        // 2b. Prewarm hot Keychain entries (and negative misses) in background to avoid main-thread Mach IPC storms.
        storage.prewarmKeychainCacheInBackground()

        // 3. Apply persisted theme mode and iPhone Duo posture preview mode across UIKit appearance system.
        applyStoredTheme(animated: false)
        applyStoredDuoPosturePreviewMode()

        // 4. Hydrate cached AI Lab passcode status from Keychain.
        reloadAiLabClaims()

        // 5. Wire download progress broadcast to NotificationCenter.
        Task {
            await downloadManager.setProgressHandler { event in
                Task { @MainActor in
                    AppStateStore.shared.handleDownloadProgress(event)
                }
            }
        }

        // 6. Wire LAN config server callbacks.
        configureLanServerCallbacks(lanServer)

        // 7. Load merged CMS config (with site overrides applied) & active site without redundant cold-start broadcast.
        reloadConfig(postNotification: false)

        // 7b. Refresh cached netdisk count on external state changes (skip when reloadConfig/sync already refreshed it).
        NotificationCenter.default.addObserver(
            forName: .marcoStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            if (note.userInfo?["netdiskCountRefreshed"] as? Bool) == true {
                return
            }
            Task { @MainActor [weak self] in
                self?.refreshCachedNetdiskCount()
            }
        }

        // 8. Trigger debounced startup WebDAV auto-sync when enabled.
        scheduleAutoSyncIfEnabled(delaySeconds: 1.5)
    }

    public func handleSceneDidBecomeActive() {
        let storageRef = storage
        Task.detached(priority: .utility) {
            await CatpawSourceHost.shared.onAppResumed()
            if MarcoBuildCapabilities.hasCatpaw {
                _ = await CatpawSourceHost.shared.syncNetdiskConfig(from: storageRef)
            }
        }
    }

    public func handleSceneDidEnterBackground() {
        // Keep privacy hygiene strict when moving to background while Privacy Space is locked.
        if !isPrivacySpaceUnlocked {
            PosterImageLoader.shared.purgePrivateMemoryCache()
            StylizedTitleLogoService.shared.purgePrivateMemoryCache()
        }
    }

    private var cachedLoggedInNetdiskCount: Int = 0

    // MARK: - Config, Sites & Subscriptions

    public func reloadConfig(postNotification: Bool = true) {
        SpiderPluginRegistry.shared.setGatewayConfig(storage.spiderGatewayConfig())
        if !cachedDepotSwitchByKey.isEmpty {
            let activeSubIds = Set(
                storage.subscriptions()
                    .filter { $0.enabled && ($0.isEffectivelyPrivate == isPrivacySpaceUnlocked) }
                    .map(\.id)
            )
            cachedDepotSwitchByKey = cachedDepotSwitchByKey.filter { key, _ in
                guard let sep = key.firstIndex(of: "|") else { return false }
                let subId = String(key[..<sep])
                return activeSubIds.contains(subId)
            }
        }
        config = storage.mergedConfig()
        refreshCachedNetdiskCount()
        let pool = visibleAvailableSites()
        let prefs = storage.preferences()
        let desiredPreviewOverride = MarcoSimulatedPostureOverride.parse(rawValue: prefs.duoPosturePreviewMode)
        if MarcoFormFactorPostureCoordinator.shared.userPreferenceOverride != desiredPreviewOverride {
            MarcoFormFactorPostureCoordinator.shared.applyUserPreviewMode(prefs.duoPosturePreviewMode)
        }

        if let current = activeSite,
           let resolvedCurrent = storage.resolveSite(matching: current.key, in: pool)
        {
            activeSite = resolvedCurrent
        } else if !prefs.selectedSiteKey.isEmpty,
                  let selected = storage.resolveSite(matching: prefs.selectedSiteKey, in: pool),
                  !selected.isBannerNoticeSite
        {
            activeSite = selected
        } else if !prefs.preferredSiteKey.isEmpty,
                  let preferred = storage.resolveSite(matching: prefs.preferredSiteKey, in: pool),
                  !preferred.isBannerNoticeSite
        {
            activeSite = preferred
        } else {
            activeSite = CspBridge.selectDefaultSite(
                from: pool,
                preferredKey: prefs.preferredSiteKey,
                selectedKey: prefs.selectedSiteKey
            )
        }

        if postNotification {
            NotificationCenter.default.post(
                name: .marcoStateDidChange,
                object: self,
                userInfo: ["netdiskCountRefreshed": true]
            )
        }
    }

    public func refreshCachedNetdiskCount() {
        cachedLoggedInNetdiskCount = storage.loggedInNetdiskDrives().count
    }

    /// Synchronizes all logged-in netdisk credentials into CatPaw & CPython sandbox config files off the main thread,
    /// clears stale unauthenticated CMS detail caches, refreshes cached netdisk counts,
    /// broadcasts `.marcoStateDidChange` once, and returns a structured audit report.
    @MainActor
    @discardableResult
    public func syncAllNetdiskCredentials() -> NetdiskSyncAuditReport {
        let storageRef = storage
        cmsClient.clearDetailCaches()
        Task.detached(priority: .utility) {
            _ = await CatpawSourceHost.shared.syncNetdiskConfig(from: storageRef)
            await PythonSourceHost.shared.syncNetdiskSandboxFiles(from: storageRef)
            await PythonSourceHost.shared.closeAll()
        }

        let loggedInKeys = storage.loggedInNetdiskDrives()
        cachedLoggedInNetdiskCount = loggedInKeys.count
        reloadConfig(postNotification: false)
        let matchedSites = NetdiskCredentialSyncBridge.countMatchingSites(
            in: visibleAvailableSites(),
            storage: storage
        )
        let syncedFileCount = loggedInKeys.isEmpty ? 0 : (4 + 1 + loggedInKeys.count)
        let report = NetdiskSyncAuditReport(
            loggedInDriveCount: loggedInKeys.count,
            loggedInDriveKeys: loggedInKeys,
            matchedSiteCount: matchedSites,
            syncedFileCount: syncedFileCount
        )
        NotificationCenter.default.post(
            name: .marcoStateDidChange,
            object: self,
            userInfo: ["netdiskCountRefreshed": true]
        )
        return report
    }

    // MARK: - Unified Mounted Media Libraries (Home / Mine / Settings)

    public func mountedMediaLibraries() -> [MountedMediaLibraryEntry] {
        let isPriv = isPrivacySpaceUnlocked
        var entries: [MountedMediaLibraryEntry] = []
        entries.append(contentsOf: storage.embyAccounts(isPrivate: isPriv).map { .emby($0) })
        entries.append(contentsOf: storage.mediaLibraryAccounts(isPrivate: isPriv).map { .mediaAccount($0) })
        let loggedDriveKeys = Set(storage.loggedInNetdiskDrives().map { $0.lowercased() })
        let loggedNetdisks = NetdiskProvider.defaultOrder.filter { loggedDriveKeys.contains($0.rawValue.lowercased()) }
        entries.append(contentsOf: loggedNetdisks.map { .netdisk($0) })
        return entries
    }

    public func makeMediaLibrarySite(forEmby acc: EmbyAccount) -> CmsSite {
        CmsSite(
            key: "emby_\(acc.key)",
            name: acc.label.isEmpty ? "Emby" : acc.label,
            type: 3,
            api: "\(ExternalMediaLibraryDispatcher.embyPrefix)\(acc.key)",
            isPrivate: acc.isPrivate
        )
    }

    public func makeMediaLibrarySite(forMediaAccount acc: MediaLibraryAccount) -> CmsSite {
        let prefix: String
        switch acc.kind {
        case .emby: prefix = ExternalMediaLibraryDispatcher.embyPrefix
        case .jellyfin: prefix = ExternalMediaLibraryDispatcher.jellyfinPrefix
        case .plex: prefix = ExternalMediaLibraryDispatcher.plexPrefix
        case .webdav: prefix = ExternalMediaLibraryDispatcher.webdavPrefix
        case .alist: prefix = ExternalMediaLibraryDispatcher.alistPrefix
        case .smb2: prefix = ExternalMediaLibraryDispatcher.smbPrefix
        case .local: prefix = ExternalMediaLibraryDispatcher.localPrefix
        case .personalCloud: prefix = ExternalMediaLibraryDispatcher.cloudPrefix
        }
        return CmsSite(
            key: "\(acc.kind.rawValue)_\(acc.key)",
            name: acc.label.isEmpty ? acc.kind.displayName : acc.label,
            type: 3,
            api: "\(prefix)\(acc.key)",
            isPrivate: acc.isPrivate
        )
    }

    public func makeBrowserViewController(for entry: MountedMediaLibraryEntry) -> NetdiskAndMediaBrowserViewController {
        switch entry {
        case .emby(let acc):
            let site = makeMediaLibrarySite(forEmby: acc)
            return NetdiskAndMediaBrowserViewController(
                mode: .mediaLibrary(site: site, categoryId: nil, title: site.name)
            )
        case .mediaAccount(let acc):
            if acc.kind == .personalCloud,
               let providerRaw = acc.extra["provider"],
               let provider = NetdiskProvider.fromKey(providerRaw)
            {
                let rootId = acc.path.trimmingCharacters(in: .whitespacesAndNewlines)
                return NetdiskAndMediaBrowserViewController(
                    mode: .personalNetdisk(
                        provider: provider,
                        folderId: rootId.isEmpty ? provider.rootFolderId : rootId,
                        driveId: acc.extra["driveId"],
                        title: acc.label.isEmpty ? provider.displayName : acc.label
                    )
                )
            }
            let site = makeMediaLibrarySite(forMediaAccount: acc)
            return NetdiskAndMediaBrowserViewController(
                mode: .mediaLibrary(site: site, categoryId: nil, title: site.name)
            )
        case .netdisk(let provider):
            return NetdiskAndMediaBrowserViewController(
                mode: .personalNetdisk(
                    provider: provider,
                    folderId: provider.rootFolderId,
                    driveId: nil,
                    title: provider.displayName
                )
            )
        }
    }

    @discardableResult
    public func mountNetdiskFolderToLibrary(
        provider: NetdiskProvider,
        folderId: String,
        driveId: String,
        label: String
    ) -> MediaLibraryAccount {
        let isPriv = isPrivacySpaceUnlocked
        let cleanFolder = folderId.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveFolder = cleanFolder.isEmpty ? provider.rootFolderId : cleanFolder
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalLabel = cleanLabel.isEmpty ? "\(provider.displayName)目录" : "\(provider.displayName) · \(cleanLabel)"
        let key = "\(provider.rawValue)_\(effectiveFolder.replacingOccurrences(of: "/", with: "_").prefix(24))"
        var extra: [String: String] = ["provider": provider.rawValue]
        if !driveId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            extra["driveId"] = driveId.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let account = MediaLibraryAccount(
            kind: .personalCloud,
            key: key,
            label: finalLabel,
            path: effectiveFolder,
            allowCloudSync: false,
            extra: extra,
            updatedAt: Int64(Date().timeIntervalSince1970 * 1000),
            isPrivate: isPriv
        )
        storage.upsertMediaLibraryAccount(account)
        reloadConfig()
        return account
    }

    public func headers(forSiteKey siteKey: String) -> [String: String] {
        let trimmed = siteKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return activeSite?.headers ?? [:] }
        let indexed = config.headers(forSiteKey: trimmed)
        if !indexed.isEmpty {
            return indexed
        }
        if let active = activeSite, active.key == trimmed || active.rawKey == trimmed {
            return active.headers
        }
        return [:]
    }

    public func visibleAvailableSites() -> [CmsSite] {
        #if DEBUG || targetEnvironment(simulator)
        if isSimulatorDemoMode {
            return SimulatorDemoFixtures.sites
        }
        #endif
        return isPrivacySpaceUnlocked ? config.privateAvailableSites : config.publicAvailableSites
    }

    public func visibleWatchHistory() -> [WatchHistoryItem] {
        #if DEBUG || targetEnvironment(simulator)
        if isSimulatorDemoMode {
            return SimulatorDemoFixtures.watchHistory
        }
        #endif
        if isPrivacySpaceUnlocked {
            return storage.privateWatchHistory()
        }
        return storage.visiblePublicWatchHistory(for: config)
    }

    public func visibleLiveSources() -> [LiveSource] {
        #if DEBUG || targetEnvironment(simulator)
        if isSimulatorDemoMode {
            return SimulatorDemoFixtures.liveSources
        }
        #endif
        let mergedLives = isPrivacySpaceUnlocked ? config.privateSupportedLives : config.publicSupportedLives
        let standalone = storage.standaloneLiveSources(isPrivate: isPrivacySpaceUnlocked)
            .filter { $0.enabled }
            .map { $0.toLiveSource() }
        var seenKeys = Set<String>()
        var deduped: [LiveSource] = []
        for source in standalone + mergedLives {
            let normalizedUrl = source.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let key = !normalizedUrl.isEmpty ? "url:\(normalizedUrl)" : "id:\(source.id)"
            if seenKeys.insert(key).inserted {
                deduped.append(source)
            }
        }
        return deduped
    }

    public var loggedInNetdiskCount: Int {
        cachedLoggedInNetdiskCount
    }

    public func selectSite(_ site: CmsSite, postStateNotification: Bool = true) {
        let previousSiteKey = activeSite?.key
        activeSite = site
        if !isSimulatorDemoMode, let previousSiteKey, previousSiteKey != site.key {
            cmsClient.abortInFlightScriptHosts(resetRuntimePools: false)
        }
        if !isSimulatorDemoMode && (isPrivacySpaceUnlocked || !site.isEffectivelyPrivate) {
            storage.updatePreferences { prefs in
                prefs.selectedSiteKey = site.key
            }
        }
        if postStateNotification {
            NotificationCenter.default.post(name: .marcoSiteDidChange, object: self)
            NotificationCenter.default.post(name: .marcoStateDidChange, object: self)
        }
    }

    /// Returns all currently enabled & visible subscriptions that contain a multi-depot warehouse directory.
    public func multiDepotSubscriptions() -> [SubscriptionEntry] {
        storage.subscriptions().filter { sub in
            sub.enabled
                && (sub.isEffectivelyPrivate == isPrivacySpaceUnlocked)
                && !sub.depots.isEmpty
        }
    }

    /// Returns the multi-depot subscription owning the active site, or the first visible multi-depot subscription.
    public func activeMultiDepotSubscription() -> SubscriptionEntry? {
        let multi = multiDepotSubscriptions()
        if let activeSubId = activeSite?.subscriptionId,
           !activeSubId.isEmpty,
           let matched = multi.first(where: { $0.id == activeSubId })
        {
            return matched
        }
        return multi.first
    }

    /// Flattens all visible sub-depots paired with their owning multi-depot subscription.
    public func allVisibleDepots() -> [(subscription: SubscriptionEntry, depot: CmsDepot)] {
        var result: [(subscription: SubscriptionEntry, depot: CmsDepot)] = []
        for sub in multiDepotSubscriptions() {
            for depot in sub.depots where (sub.isEffectivelyPrivate || depot.isPrivate) == isPrivacySpaceUnlocked {
                result.append((sub, depot))
            }
        }
        return result
    }

    private static func depotSwitchCacheKey(subscriptionId: String, depotUrl: String) -> String {
        "\(subscriptionId)|\(depotUrl.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    public func invalidateDepotSwitchCache(forSubscriptionId subscriptionId: String? = nil) {
        if let subId = subscriptionId, !subId.isEmpty {
            let prefix = "\(subId)|"
            cachedDepotSwitchByKey = cachedDepotSwitchByKey.filter { !$0.key.hasPrefix(prefix) }
        } else {
            cachedDepotSwitchByKey.removeAll()
        }
    }

    /// Lists all selectable depot / repository options across enabled visible subscriptions:
    /// multi-depot subscriptions emit each visible `CmsDepot`; single-repo subscriptions emit themselves (`depot: nil`).
    public func allSelectableDepotOptions() -> [SelectableDepotOption] {
        let visibleSubs = storage.subscriptions().filter { sub in
            sub.enabled && (sub.isEffectivelyPrivate == isPrivacySpaceUnlocked)
        }
        let resolvedActiveSubId: String = {
            if let siteSubId = activeSite?.subscriptionId, !siteSubId.isEmpty {
                return siteSubId
            }
            return visibleSubs.first?.id ?? ""
        }()

        var options: [SelectableDepotOption] = []
        var seenIds = Set<String>()

        for sub in visibleSubs {
            let visibleDepots = sub.depots.filter { (sub.isEffectivelyPrivate || $0.isPrivate) == isPrivacySpaceUnlocked }
            if !visibleDepots.isEmpty {
                let activeUrlClean = sub.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                let activeNameClean = sub.activeDepotName.trimmingCharacters(in: .whitespacesAndNewlines)
                let isSubActive = (sub.id == resolvedActiveSubId)

                for depot in visibleDepots {
                    let depotUrlClean = depot.url.trimmingCharacters(in: .whitespacesAndNewlines)
                    let depotTitle = depot.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? sub.name
                        : depot.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let optId = "depot|\(sub.id)|\(depotUrlClean)"
                    guard seenIds.insert(optId).inserted else { continue }
                    let matchesActiveDepot = (!activeUrlClean.isEmpty && activeUrlClean == depotUrlClean)
                        || (activeUrlClean.isEmpty && !activeNameClean.isEmpty && activeNameClean == depotTitle)
                    options.append(
                        SelectableDepotOption(
                            id: optId,
                            title: depotTitle,
                            subscriptionId: sub.id,
                            subscription: sub,
                            depot: depot,
                            isActive: isSubActive && matchesActiveDepot
                        )
                    )
                }
            } else {
                let optId = "sub|\(sub.id)"
                guard seenIds.insert(optId).inserted else { continue }
                let cleanTitle = sub.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "默认订阅"
                    : sub.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let isSubActive = (sub.id == resolvedActiveSubId)
                options.append(
                    SelectableDepotOption(
                        id: optId,
                        title: cleanTitle,
                        subscriptionId: sub.id,
                        subscription: sub,
                        depot: nil,
                        isActive: isSubActive
                    )
                )
            }
        }

        #if DEBUG || targetEnvironment(simulator)
        if isSimulatorDemoMode && options.isEmpty {
            let demoSub = SubscriptionEntry(
                id: "sim_demo",
                name: "极光演示仓库",
                url: "demo://studio-cinema/config.json",
                group: "演示分组",
                isPrivate: false,
                enabled: true,
                siteCount: SimulatorDemoFixtures.sites.count,
                activeDepotUrl: "demo://studio-cinema/main",
                activeDepotName: "极光演示主仓",
                depots: []
            )
            return [
                SelectableDepotOption(
                    id: "sub|sim_demo",
                    title: "极光演示仓库",
                    subscriptionId: "sim_demo",
                    subscription: demoSub,
                    depot: nil,
                    isActive: true
                )
            ]
        }
        #endif

        return options
    }

    /// Resolves the active `SelectableDepotOption` corresponding to `site` (or current `activeSite`).
    public func activeDepotOption(for site: CmsSite?) -> SelectableDepotOption? {
        let options = allSelectableDepotOptions()
        guard !options.isEmpty else { return nil }

        if let targetSite = site ?? activeSite, !targetSite.subscriptionId.isEmpty {
            let subOptions = options.filter { $0.subscriptionId == targetSite.subscriptionId }
            if !subOptions.isEmpty {
                if let activeMatch = subOptions.first(where: { $0.isActive }) {
                    return activeMatch
                }
                if let sub = subOptions.first?.subscription {
                    let activeUrlClean = sub.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                    let activeNameClean = sub.activeDepotName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !activeUrlClean.isEmpty,
                       let urlMatch = subOptions.first(where: {
                           $0.depot?.url.trimmingCharacters(in: .whitespacesAndNewlines) == activeUrlClean
                       })
                    {
                        return urlMatch
                    }
                    if !activeNameClean.isEmpty,
                       let nameMatch = subOptions.first(where: { $0.title == activeNameClean })
                    {
                        return nameMatch
                    }
                }
                return subOptions.first
            }
        }

        return options.first(where: { $0.isActive }) ?? options.first
    }

    /// Returns currently loaded/cached available sites belonging to `option`.
    public func sitesInDepotOption(_ option: SelectableDepotOption) -> [CmsSite] {
        #if DEBUG || targetEnvironment(simulator)
        if isSimulatorDemoMode && option.subscriptionId == "sim_demo" {
            return SimulatorDemoFixtures.sites
        }
        #endif

        let visiblePool = visibleAvailableSites()
        guard let depot = option.depot else {
            return visiblePool.filter { $0.subscriptionId == option.subscriptionId }
        }

        let liveSub = storage.subscriptions().first(where: { $0.id == option.subscriptionId }) ?? option.subscription
        let cleanDepotUrl = depot.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanActiveUrl = liveSub.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let isCurrentlyLoaded = (!cleanActiveUrl.isEmpty && cleanActiveUrl == cleanDepotUrl)
            || (cleanActiveUrl.isEmpty && !liveSub.activeDepotName.isEmpty && liveSub.activeDepotName == depot.name)

        if isCurrentlyLoaded {
            return visiblePool.filter { $0.subscriptionId == option.subscriptionId }
        }

        let cacheKey = Self.depotSwitchCacheKey(subscriptionId: option.subscriptionId, depotUrl: cleanDepotUrl)
        if let cached = cachedDepotSwitchByKey[cacheKey] {
            return cached.sites.filter { $0.isEffectivelyPrivate == isPrivacySpaceUnlocked }
        }
        return []
    }

    /// Activates `option` (using instant 0ms sub-depot cache when available, or fetching via 5.0s concurrent UA race)
    /// and returns its visible available sites.
    @discardableResult
    public func activateDepotOption(_ option: SelectableDepotOption) async throws -> [CmsSite] {
        #if DEBUG || targetEnvironment(simulator)
        if isSimulatorDemoMode && option.subscriptionId == "sim_demo" {
            return SimulatorDemoFixtures.sites
        }
        #endif

        let liveSub = storage.subscriptions().first(where: { $0.id == option.subscriptionId }) ?? option.subscription
        if let depot = option.depot {
            let cleanDepotUrl = depot.url.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanActiveUrl = liveSub.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            let isAlreadyActive = (!cleanActiveUrl.isEmpty && cleanActiveUrl == cleanDepotUrl)
                || (cleanActiveUrl.isEmpty && !liveSub.activeDepotName.isEmpty && liveSub.activeDepotName == depot.name)
            if isAlreadyActive {
                let existing = visibleAvailableSites().filter { $0.subscriptionId == liveSub.id }
                if !existing.isEmpty {
                    return existing
                }
            }
            _ = try await switchDepot(depot, for: liveSub)
            return visibleAvailableSites().filter { $0.subscriptionId == liveSub.id }
        }

        return visibleAvailableSites().filter { $0.subscriptionId == option.subscriptionId }
    }

    private func focusFirstAvailableSite(
        inSubscriptionId subId: String,
        postStateNotification: Bool = true
    ) {
        let pool = visibleAvailableSites()
        let subSites = pool.filter { $0.subscriptionId == subId }
        if let target = CspBridge.selectDefaultSite(from: subSites) {
            selectSite(target, postStateNotification: postStateNotification)
        }
    }

    private func scheduleBackgroundNetdiskExtractionIfNeeded(
        from parsedConfig: CmsConfig,
        isPrivate: Bool
    ) {
        guard !isPrivate else { return }
        let storageRef = storage
        Task.detached(priority: .utility) {
            let imported = NetdiskCredentialSyncBridge.extractAndImportMissingCredentials(
                fromNonPrivateConfig: parsedConfig,
                storage: storageRef
            )
            guard imported > 0 else { return }
            _ = await CatpawSourceHost.shared.syncNetdiskConfig(from: storageRef)
            await PythonSourceHost.shared.syncNetdiskSandboxFiles(from: storageRef)
            await MainActor.run {
                AppStateStore.shared.refreshCachedNetdiskCount()
            }
        }
    }

    private func finalizeSubscriptionMutation(
        savedEntry: SubscriptionEntry,
        savedConfig: CmsConfig,
        focusSubscriptionSites: Bool
    ) {
        cmsClient.clearDetailCaches()
        reloadConfig(postNotification: false)
        if focusSubscriptionSites {
            focusFirstAvailableSite(inSubscriptionId: savedEntry.id, postStateNotification: false)
        }
        NotificationCenter.default.post(
            name: .marcoStateDidChange,
            object: self,
            userInfo: ["netdiskCountRefreshed": true]
        )
        scheduleBackgroundNetdiskExtractionIfNeeded(
            from: savedConfig,
            isPrivate: savedEntry.isEffectivelyPrivate
        )
        if !savedEntry.isEffectivelyPrivate {
            scheduleAutoSyncIfEnabled(delaySeconds: 2.5)
        }
    }

    public func addSubscriptionFromUrl(
        _ rawUrl: String,
        name: String = "",
        group: String = "默认分组",
        isPrivate: Bool = false
    ) async throws -> SubscriptionEntry {
        let effectivePrivate = isPrivate || isPrivacySpaceUnlocked
        let resolved = try await cmsClient.resolveSubscriptionInput(
            urlInput: rawUrl,
            defaultGroup: group,
            isPrivate: effectivePrivate,
            defaultName: name,
            perRequestTimeoutSeconds: 5.0,
            concurrentUaRace: true
        )
        let trimmedCustom = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName: String = {
            if !trimmedCustom.isEmpty { return trimmedCustom }
            if !resolved.depots.isEmpty {
                let host = URL(string: resolved.warehouseUrl.isEmpty ? resolved.origin : resolved.warehouseUrl)?.host ?? ""
                if !host.isEmpty { return "\(host) 多仓" }
                if !resolved.activeDepotName.isEmpty { return resolved.activeDepotName }
                return "多仓订阅"
            }
            if let host = URL(string: resolved.origin)?.host, !host.isEmpty { return host }
            if resolved.config.sites.count == 1 { return resolved.config.sites[0].name }
            return "订阅源"
        }()

        let storageRef = storage
        let saved = try await Task.detached(priority: .userInitiated) {
            let result = try storageRef.upsertSubscription(
                name: displayName,
                url: resolved.origin,
                rawContent: resolved.rawContent,
                group: group,
                isPrivate: effectivePrivate,
                warehouseUrl: resolved.warehouseUrl,
                activeDepotUrl: resolved.activeDepotUrl,
                activeDepotName: resolved.activeDepotName,
                depots: resolved.depots
            )
            _ = storageRef.mergedConfig()
            return result
        }.value

        finalizeSubscriptionMutation(
            savedEntry: saved.entry,
            savedConfig: saved.config,
            focusSubscriptionSites: true
        )
        return saved.entry
    }

    /// Async raw-text import supporting pasted multi-depot JSON (`urls`/`storeHouse`/`depots`),
    /// single-repo JSON/JSONC, Base64/Hex-AES, M3U/TXT, or pasted remote URLs.
    public func addSubscriptionFromRawInput(
        _ rawInput: String,
        name: String,
        group: String = "默认分组",
        isPrivate: Bool = false
    ) async throws -> SubscriptionEntry {
        let effectivePrivate = isPrivate || isPrivacySpaceUnlocked
        let resolved = try await cmsClient.resolveSubscriptionInput(
            rawTextInput: rawInput,
            defaultGroup: group,
            isPrivate: effectivePrivate,
            defaultName: name,
            perRequestTimeoutSeconds: 5.0,
            concurrentUaRace: true
        )
        let trimmedCustom = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName: String = {
            if !trimmedCustom.isEmpty { return trimmedCustom }
            if !resolved.depots.isEmpty {
                if !resolved.activeDepotName.isEmpty { return "\(resolved.activeDepotName) 多仓" }
                return "本地多仓订阅"
            }
            return "本地 JSON 订阅"
        }()

        let storageRef = storage
        let saved = try await Task.detached(priority: .userInitiated) {
            let result = try storageRef.upsertSubscription(
                name: displayName,
                url: resolved.origin,
                rawContent: resolved.rawContent,
                group: group,
                isPrivate: effectivePrivate,
                warehouseUrl: resolved.warehouseUrl,
                activeDepotUrl: resolved.activeDepotUrl,
                activeDepotName: resolved.activeDepotName,
                depots: resolved.depots
            )
            _ = storageRef.mergedConfig()
            return result
        }.value

        finalizeSubscriptionMutation(
            savedEntry: saved.entry,
            savedConfig: saved.config,
            focusSubscriptionSites: true
        )
        return saved.entry
    }

    public func addSubscriptionFromRawJson(
        _ rawJson: String,
        name: String,
        group: String = "默认分组",
        isPrivate: Bool = false
    ) throws -> SubscriptionEntry {
        let effectivePrivate = isPrivate || isPrivacySpaceUnlocked
        let parsed = try CmsParser.parseConfig(
            rawJson,
            origin: "",
            defaultGroup: group,
            isPrivate: effectivePrivate,
            defaultName: name
        )
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "本地 JSON 订阅" : name
        let saved = try storage.upsertSubscription(
            name: cleanName,
            url: "",
            rawContent: rawJson,
            group: group,
            isPrivate: effectivePrivate,
            depots: parsed.depots
        )
        finalizeSubscriptionMutation(
            savedEntry: saved.entry,
            savedConfig: saved.config,
            focusSubscriptionSites: false
        )
        return saved.entry
    }

    @discardableResult
    public func switchDepot(_ depot: CmsDepot, for subscription: SubscriptionEntry) async throws -> SubscriptionEntry {
        let effectiveWarehouse = subscription.warehouseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? subscription.url
            : subscription.warehouseUrl
        let targetDepotUrl = depot.url.trimmingCharacters(in: .whitespacesAndNewlines)

        // Cache the previous active sub-depot before switching away so switching back is 0ms.
        let prevDepotUrl = subscription.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? subscription.url.trimmingCharacters(in: .whitespacesAndNewlines)
            : subscription.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prevDepotUrl.isEmpty,
           prevDepotUrl != targetDepotUrl,
           !subscription.rawContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           subscription.depots.contains(where: { $0.url.trimmingCharacters(in: .whitespacesAndNewlines) == prevDepotUrl })
        {
            let prevCacheKey = Self.depotSwitchCacheKey(subscriptionId: subscription.id, depotUrl: prevDepotUrl)
            if cachedDepotSwitchByKey[prevCacheKey] == nil {
                let currentSubSites = visibleAvailableSites().filter { $0.subscriptionId == subscription.id }
                let parsedPrev = (try? CmsParser.parseConfig(
                    subscription.rawContent,
                    origin: subscription.url,
                    defaultGroup: subscription.group,
                    isPrivate: subscription.isEffectivelyPrivate,
                    subscriptionId: subscription.id,
                    defaultName: subscription.activeDepotName
                )) ?? CmsConfig(sites: currentSubSites, depots: subscription.depots)
                let prevResolved = ResolvedSubscriptionInput(
                    rawContent: subscription.rawContent,
                    origin: subscription.url,
                    warehouseUrl: effectiveWarehouse,
                    activeDepotUrl: prevDepotUrl,
                    activeDepotName: subscription.activeDepotName,
                    depots: subscription.depots,
                    config: parsedPrev
                )
                let prevSites = currentSubSites.isEmpty ? parsedPrev.availableSites : currentSubSites
                cachedDepotSwitchByKey[prevCacheKey] = (resolved: prevResolved, sites: prevSites)
            }
        }

        let targetCacheKey = Self.depotSwitchCacheKey(subscriptionId: subscription.id, depotUrl: targetDepotUrl)
        if !isSimulatorDemoMode {
            cmsClient.abortInFlightScriptHosts(resetRuntimePools: false)
        }
        let resolved: ResolvedSubscriptionInput
        if let cached = cachedDepotSwitchByKey[targetCacheKey] {
            resolved = cached.resolved
        } else {
            resolved = try await cmsClient.resolveDepotSwitch(
                depot,
                existingDepots: subscription.depots,
                warehouseUrl: effectiveWarehouse,
                defaultGroup: subscription.group,
                isPrivate: subscription.isEffectivelyPrivate,
                subscriptionId: subscription.id,
                maxRequests: 6,
                totalTimeoutSeconds: 6.0,
                perRequestTimeoutSeconds: 3.5,
                concurrentUaRace: true
            )
        }

        let storageRef = storage
        let saved = try await Task.detached(priority: .userInitiated) {
            let result = try storageRef.upsertSubscription(
                id: subscription.id,
                name: subscription.name,
                url: resolved.origin,
                rawContent: resolved.rawContent,
                group: subscription.group,
                isPrivate: subscription.isPrivate,
                enabled: subscription.enabled,
                warehouseUrl: resolved.warehouseUrl,
                activeDepotUrl: resolved.activeDepotUrl,
                activeDepotName: resolved.activeDepotName,
                depots: resolved.depots
            )
            _ = storageRef.mergedConfig()
            return result
        }.value

        finalizeSubscriptionMutation(
            savedEntry: saved.entry,
            savedConfig: saved.config,
            focusSubscriptionSites: true
        )

        let scopedSites = visibleAvailableSites().filter { $0.subscriptionId == saved.entry.id }
        let cachedSites = scopedSites.isEmpty ? resolved.config.availableSites : scopedSites
        cachedDepotSwitchByKey[targetCacheKey] = (resolved: resolved, sites: cachedSites)
        let resolvedActiveClean = resolved.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !resolvedActiveClean.isEmpty && resolvedActiveClean != targetDepotUrl {
            let resolvedKey = Self.depotSwitchCacheKey(subscriptionId: subscription.id, depotUrl: resolvedActiveClean)
            cachedDepotSwitchByKey[resolvedKey] = (resolved: resolved, sites: cachedSites)
        }

        return saved.entry
    }

    /// Merges multiple selected sub-depots into a single auto-grouped subscription while keeping
    /// the original warehouse URL and full sub-depot directory intact for future switching.
    @discardableResult
    public func mergeDepots(
        _ selectedDepots: [CmsDepot],
        for subscription: SubscriptionEntry,
        onProgress: (@Sendable (Int, Int, String) -> Void)? = nil
    ) async throws -> SubscriptionEntry {
        let effectiveWarehouse = subscription.warehouseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? subscription.url
            : subscription.warehouseUrl
        let resolved = try await cmsClient.mergeDepots(
            selectedDepots,
            allDepots: subscription.depots,
            warehouseUrl: effectiveWarehouse,
            defaultGroup: subscription.group,
            isPrivate: subscription.isEffectivelyPrivate,
            subscriptionId: subscription.id,
            perDepotTimeoutSeconds: 8.0,
            onProgress: onProgress
        )
        let storageRef = storage
        let saved = try await Task.detached(priority: .userInitiated) {
            let result = try storageRef.upsertSubscription(
                id: subscription.id,
                name: subscription.name,
                url: resolved.origin,
                rawContent: resolved.rawContent,
                group: subscription.group,
                isPrivate: subscription.isPrivate,
                enabled: subscription.enabled,
                warehouseUrl: resolved.warehouseUrl,
                activeDepotUrl: resolved.activeDepotUrl,
                activeDepotName: resolved.activeDepotName,
                depots: resolved.depots
            )
            _ = storageRef.mergedConfig()
            return result
        }.value

        finalizeSubscriptionMutation(
            savedEntry: saved.entry,
            savedConfig: saved.config,
            focusSubscriptionSites: true
        )
        return saved.entry
    }

    /// Deletes one or more sub-depots from a multi-depot subscription, protecting at least one remaining depot
    /// (preserving the active depot if all depots were targeted), invalidating cached depot switch snapshots,
    /// smoothly switching to the first remaining depot when the active depot is removed, and persisting changes.
    @discardableResult
    public func deleteDepots(
        _ depotsToDelete: [CmsDepot],
        from subscription: SubscriptionEntry
    ) async throws -> (entry: SubscriptionEntry, deletedCount: Int, switchedToFallback: CmsDepot?) {
        let liveSub = storage.subscriptions().first(where: { $0.id == subscription.id }) ?? subscription
        guard !liveSub.depots.isEmpty else {
            throw MarcoError.invalidFormat("当前订阅不包含可删除的子仓库")
        }

        let targetUrls = Set(
            depotsToDelete
                .map { $0.url.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        guard !targetUrls.isEmpty else {
            return (entry: liveSub, deletedCount: 0, switchedToFallback: nil)
        }
        guard liveSub.depots.count > 1 else {
            throw MarcoError.invalidFormat("至少需保留 1 个有效子仓库")
        }

        guard let removal = storage.removeDepots(urls: targetUrls, fromSubscriptionId: liveSub.id) else {
            throw MarcoError.invalidFormat("未找到要更新的多仓订阅")
        }
        let deletedCount = max(0, liveSub.depots.count - removal.updatedEntry.depots.count)
        guard deletedCount > 0 else {
            throw MarcoError.invalidFormat("至少需保留 1 个有效子仓库")
        }

        let remainingLower = Set(
            removal.updatedEntry.depots.map { $0.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        )
        for depot in liveSub.depots {
            let cleanUrl = depot.url.trimmingCharacters(in: .whitespacesAndNewlines)
            if !remainingLower.contains(cleanUrl.lowercased()) {
                let cacheKey = Self.depotSwitchCacheKey(subscriptionId: liveSub.id, depotUrl: cleanUrl)
                cachedDepotSwitchByKey.removeValue(forKey: cacheKey)
            }
        }

        var finalEntry = removal.updatedEntry
        var switchedFallback: CmsDepot? = nil
        if removal.removedActiveDepot, let fallback = removal.fallbackDepot {
            var switchedOnline = false
            if !isSimulatorDemoMode {
                if let switched = try? await switchDepot(fallback, for: removal.updatedEntry) {
                    finalEntry = switched
                    switchedFallback = fallback
                    switchedOnline = true
                }
            }
            if !switchedOnline {
                var patched = removal.updatedEntry
                patched.activeDepotUrl = fallback.url
                patched.activeDepotName = fallback.name
                var allSubs = storage.subscriptions()
                if let idx = allSubs.firstIndex(where: { $0.id == patched.id }) {
                    allSubs[idx] = patched
                    storage.saveSubscriptions(allSubs)
                }
                finalEntry = patched
                switchedFallback = fallback
            }
        }

        cmsClient.clearDetailCaches()
        reloadConfig(postNotification: true)
        if !finalEntry.isEffectivelyPrivate {
            scheduleAutoSyncIfEnabled(delaySeconds: 2.5)
        }
        return (entry: finalEntry, deletedCount: deletedCount, switchedToFallback: switchedFallback)
    }

    /// Re-fetches a remote URL or multi-depot warehouse subscription and updates local content/depots in place.
    @discardableResult
    public func refreshSubscription(_ subscription: SubscriptionEntry) async throws -> SubscriptionEntry {
        invalidateDepotSwitchCache(forSubscriptionId: subscription.id)
        let cleanWarehouse = subscription.warehouseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUrl = subscription.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanActiveDepot = subscription.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let storageRef = storage

        let saved: (entry: SubscriptionEntry, config: CmsConfig)
        if !cleanWarehouse.isEmpty {
            let whFetched = try await cmsClient.fetchConfig(
                from: cleanWarehouse,
                defaultGroup: subscription.group,
                isPrivate: subscription.isEffectivelyPrivate,
                subscriptionId: subscription.id,
                defaultName: subscription.name,
                timeoutOverride: 5.0,
                concurrentUaRace: true
            )
            let updatedDepots = whFetched.config.depots.isEmpty ? subscription.depots : whFetched.config.depots
            if whFetched.config.isMultiDepotOnly, !updatedDepots.isEmpty {
                let preferred = updatedDepots.first(where: { $0.url == cleanActiveDepot })
                    ?? updatedDepots.first(where: { $0.name == subscription.activeDepotName })
                let resolved: ResolvedSubscriptionInput
                if let chosen = preferred,
                   let directSwitch = try? await cmsClient.resolveDepotSwitch(
                       chosen,
                       existingDepots: updatedDepots,
                       warehouseUrl: cleanWarehouse,
                       defaultGroup: subscription.group,
                       isPrivate: subscription.isEffectivelyPrivate,
                       subscriptionId: subscription.id,
                       maxRequests: 6,
                       totalTimeoutSeconds: 6.0,
                       perRequestTimeoutSeconds: 3.5,
                       concurrentUaRace: true
                   )
                {
                    resolved = directSwitch
                } else {
                    resolved = try await cmsClient.resolveSubscriptionInput(
                        urlInput: cleanWarehouse,
                        defaultGroup: subscription.group,
                        isPrivate: subscription.isEffectivelyPrivate,
                        subscriptionId: subscription.id,
                        defaultName: subscription.name,
                        perRequestTimeoutSeconds: 5.0,
                        concurrentUaRace: true
                    )
                }
                let nextDepots = resolved.depots.isEmpty ? updatedDepots : resolved.depots
                saved = try await Task.detached(priority: .userInitiated) {
                    let result = try storageRef.upsertSubscription(
                        id: subscription.id,
                        name: subscription.name,
                        url: resolved.origin,
                        rawContent: resolved.rawContent,
                        group: subscription.group,
                        isPrivate: subscription.isPrivate,
                        enabled: subscription.enabled,
                        warehouseUrl: cleanWarehouse,
                        activeDepotUrl: resolved.activeDepotUrl,
                        activeDepotName: resolved.activeDepotName,
                        depots: nextDepots
                    )
                    _ = storageRef.mergedConfig()
                    return result
                }.value
            } else {
                let rawWhContent = whFetched.rawContent
                saved = try await Task.detached(priority: .userInitiated) {
                    let result = try storageRef.upsertSubscription(
                        id: subscription.id,
                        name: subscription.name,
                        url: cleanWarehouse,
                        rawContent: rawWhContent,
                        group: subscription.group,
                        isPrivate: subscription.isPrivate,
                        enabled: subscription.enabled,
                        warehouseUrl: cleanWarehouse,
                        depots: updatedDepots
                    )
                    _ = storageRef.mergedConfig()
                    return result
                }.value
            }
        } else {
            let targetUrl = !cleanActiveDepot.isEmpty ? cleanActiveDepot : cleanUrl
            guard !targetUrl.isEmpty else {
                throw MarcoError.invalidFormat("本地 JSON 订阅不含远程地址，无法在线刷新")
            }
            let resolved = try await cmsClient.resolveSubscriptionInput(
                urlInput: targetUrl,
                defaultGroup: subscription.group,
                isPrivate: subscription.isEffectivelyPrivate,
                subscriptionId: subscription.id,
                defaultName: subscription.name,
                perRequestTimeoutSeconds: 5.0,
                concurrentUaRace: true
            )
            let nextWarehouse = resolved.warehouseUrl.isEmpty ? subscription.warehouseUrl : resolved.warehouseUrl
            let nextActiveDepotUrl = resolved.activeDepotUrl.isEmpty ? subscription.activeDepotUrl : resolved.activeDepotUrl
            let nextActiveDepotName = resolved.activeDepotName.isEmpty ? subscription.activeDepotName : resolved.activeDepotName
            let nextDepots = resolved.depots.isEmpty ? subscription.depots : resolved.depots
            saved = try await Task.detached(priority: .userInitiated) {
                let result = try storageRef.upsertSubscription(
                    id: subscription.id,
                    name: subscription.name,
                    url: resolved.origin,
                    rawContent: resolved.rawContent,
                    group: subscription.group,
                    isPrivate: subscription.isPrivate,
                    enabled: subscription.enabled,
                    warehouseUrl: nextWarehouse,
                    activeDepotUrl: nextActiveDepotUrl,
                    activeDepotName: nextActiveDepotName,
                    depots: nextDepots
                )
                _ = storageRef.mergedConfig()
                return result
            }.value
        }

        finalizeSubscriptionMutation(
            savedEntry: saved.entry,
            savedConfig: saved.config,
            focusSubscriptionSites: false
        )
        return saved.entry
    }

    // MARK: - WebDAV Auto-Sync & Extra Native Preferences

    /// High-RAM (6 GB+) libmpv 256 MiB demuxer large-buffer preference backed by `PlaybackPreferences.iosMpvLargeBuffer`.
    public var isMpvLargeBufferEnabled: Bool {
        get {
            storage.preferences().iosMpvLargeBuffer
        }
        set {
            storage.updatePreferences { $0.iosMpvLargeBuffer = newValue }
            NotificationCenter.default.post(name: .marcoStateDidChange, object: self)
        }
    }

    /// Broadcasts public data mutation (history / favorites / subscriptions) and triggers debounced WebDAV auto-sync.
    public func notifyMutatedPublicData() {
        NotificationCenter.default.post(name: .marcoStateDidChange, object: self)
        scheduleAutoSyncIfEnabled(delaySeconds: 3.0)
    }

    /// Debounced background WebDAV bidirectional sync when `webDavConfig.autoSync == true` and configured.
    public func scheduleAutoSyncIfEnabled(delaySeconds: Double = 2.5) {
        #if DEBUG || targetEnvironment(simulator)
        if isSimulatorDemoMode { return }
        #endif
        let cfg = storage.loadWebDavConfig()
        guard cfg.isConfigured, cfg.autoSync else { return }

        autoSyncTask?.cancel()
        autoSyncTask = Task { [weak self] in
            if delaySeconds > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            }
            guard !Task.isCancelled, let self = self else { return }
            guard !self.isAutoSyncRunning else { return }
            let liveCfg = self.storage.loadWebDavConfig()
            guard liveCfg.isConfigured, liveCfg.autoSync else { return }
            self.isAutoSyncRunning = true
            defer { self.isAutoSyncRunning = false }
            do {
                let summary = try await self.webDavSync.syncNow()
                if summary.changed || summary.subscriptionsChanged {
                    self.reloadConfig()
                } else {
                    NotificationCenter.default.post(name: .marcoStateDidChange, object: self)
                }
            } catch {
                // Keep background auto-sync non-intrusive; failure reason is stored in WebDavConfig.lastSyncStatus.
            }
        }
    }

    // MARK: - Web Media Sniffer Bridge

    /// Bridges `HeadlessMediaWebSniffer` with active subscription `rules` and `ads`.
    public func sniffPlayableMedia(
        urlString: String,
        headers: [String: String] = [:],
        timeoutMs: Int = 12_000,
        clickScript: String = ""
    ) async -> SniffedMediaResult? {
        let rules: [WebSniffRule] = config.rules.map { rule in
            WebSniffRule(
                hosts: rule.hosts,
                regex: rule.regex,
                exclude: rule.exclude,
                clickScript: rule.combinedClickScript
            )
        }
        return await HeadlessMediaWebSniffer.sniff(
            urlString: urlString,
            headers: headers,
            timeoutMs: timeoutMs,
            rules: rules,
            ads: config.ads,
            clickScript: clickScript
        )
    }

    // MARK: - Theme Synchronization

    public func applyThemeMode(_ mode: AppThemeMode, animated: Bool = true) {
        storage.updatePreferences { prefs in
            prefs.appThemeMode = mode
        }
        let uiMode: MarcoThemeMode
        switch mode {
        case .system: uiMode = .system
        case .light: uiMode = .light
        case .dark: uiMode = .dark
        }
        MarcoThemeManager.shared.apply(uiMode, animated: animated)
        NotificationCenter.default.post(name: .marcoThemeDidChange, object: self)
    }

    public func applyStoredTheme(animated: Bool = false) {
        let mode = storage.preferences().appThemeMode
        let uiMode: MarcoThemeMode
        switch mode {
        case .system: uiMode = .system
        case .light: uiMode = .light
        case .dark: uiMode = .dark
        }
        MarcoThemeManager.shared.apply(uiMode, animated: animated)
    }

    // MARK: - Playback Preferences & iPhone Duo Posture Preview Synchronization

    /// Persists mutations to `PlaybackPreferences`, syncs `duoPosturePreviewMode` immediately, and notifies observers.
    public func savePlaybackPreferences(_ transform: (inout PlaybackPreferences) -> Void) {
        storage.updatePreferences { prefs in
            transform(&prefs)
            prefs.duoPosturePreviewMode = PlaybackPreferences.normalizeDuoPosturePreviewMode(prefs.duoPosturePreviewMode)
        }
        applyStoredDuoPosturePreviewMode()
        NotificationCenter.default.post(name: .marcoStateDidChange, object: self)
    }

    /// Persists a full `PlaybackPreferences` value, syncs `duoPosturePreviewMode` immediately, and notifies observers.
    public func savePlaybackPreferences(_ preferences: PlaybackPreferences) {
        var sanitized = preferences
        sanitized.duoPosturePreviewMode = PlaybackPreferences.normalizeDuoPosturePreviewMode(sanitized.duoPosturePreviewMode)
        storage.updatePreferences { prefs in
            prefs = sanitized
        }
        applyStoredDuoPosturePreviewMode()
        NotificationCenter.default.post(name: .marcoStateDidChange, object: self)
    }

    /// Updates and persists `PlaybackPreferences.duoPosturePreviewMode`, applying it immediately.
    public func applyDuoPosturePreviewMode(_ rawMode: String) {
        let normalized = PlaybackPreferences.normalizeDuoPosturePreviewMode(rawMode)
        storage.updatePreferences { prefs in
            prefs.duoPosturePreviewMode = normalized
        }
        MarcoFormFactorPostureCoordinator.shared.applyUserPreviewMode(normalized)
        NotificationCenter.default.post(name: .marcoStateDidChange, object: self)
    }

    /// Syncs persisted `PlaybackPreferences.duoPosturePreviewMode` into `MarcoFormFactorPostureCoordinator`.
    public func applyStoredDuoPosturePreviewMode() {
        let mode = storage.preferences().duoPosturePreviewMode
        MarcoFormFactorPostureCoordinator.shared.applyUserPreviewMode(mode)
    }

    // MARK: - 5-Tap Logo Privacy Space Entry & Exit

    public var isBiometricUnlockEnabled: Bool {
        get {
            if storage.defaults.object(forKey: Self.biometricEnabledDefaultsKey) == nil {
                return BiometricPrivacyAuth.isBiometricAvailable()
            }
            return storage.defaults.bool(forKey: Self.biometricEnabledDefaultsKey)
        }
        set {
            storage.defaults.set(newValue, forKey: Self.biometricEnabledDefaultsKey)
        }
    }

    /// Detects 5 consecutive logo taps within 2500ms to toggle Privacy Space authentication.
    /// Returns `true` when the 5-tap threshold is reached.
    @discardableResult
    public func recordLogoTap(from presenter: UIViewController) -> Bool {
        let now = Date().timeIntervalSince1970
        logoTapTimestamps = logoTapTimestamps.filter { (now - $0) <= Self.logoTapWindowSeconds }
        logoTapTimestamps.append(now)

        guard logoTapTimestamps.count >= Self.requiredLogoTaps else {
            return false
        }
        logoTapTimestamps.removeAll()
        MarcoHaptics.medium()

        if isPrivacySpaceUnlocked {
            lockPrivacySpace()
        } else {
            promptUnlockPrivacySpace(from: presenter)
        }
        return true
    }

    private func resolveActiveWindow(from presenter: UIViewController?) -> UIWindow? {
        if let presenterWindow = presenter?.viewIfLoaded?.window {
            return presenterWindow
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes where scene.activationState == .foregroundActive {
            if let key = scene.windows.first(where: { $0.isKeyWindow }) {
                return key
            }
            if let first = scene.windows.first {
                return first
            }
        }
        return scenes.flatMap(\.windows).first(where: { $0.isKeyWindow })
            ?? scenes.flatMap(\.windows).first
    }

    private func findVisibleBrandHeaderAnchor(in window: UIWindow) -> CGPoint? {
        func findHeader(in root: UIView) -> MarcoBrandHeaderView? {
            if root.isHidden || root.alpha < 0.05 { return nil }
            if let header = root as? MarcoBrandHeaderView,
               header.bounds.width > 1,
               header.bounds.height > 1
            {
                return header
            }
            for subview in root.subviews {
                if let matched = findHeader(in: subview) {
                    return matched
                }
            }
            return nil
        }
        guard let header = findHeader(in: window) else { return nil }
        let centerInWindow = header.convert(CGPoint(x: header.bounds.midX, y: header.bounds.midY), to: window)
        guard window.bounds.insetBy(dx: -24, dy: -24).contains(centerInWindow) else { return nil }
        return centerInWindow
    }

    private func performPrivacyUnlockWithCeremony(
        from presenter: UIViewController?,
        onFinished: ((Bool) -> Void)?
    ) {
        if let window = resolveActiveWindow(from: presenter) {
            let anchor = findVisibleBrandHeaderAnchor(in: window)
            PrivacyUnlockCeremonyOverlayView.play(
                in: window,
                targetAnchorPoint: anchor,
                onMidpointSwitch: { [weak self] in
                    self?.unlockPrivacySpace()
                },
                completion: {
                    onFinished?(true)
                }
            )
        } else {
            unlockPrivacySpace()
            onFinished?(true)
        }
    }

    public func promptUnlockPrivacySpace(
        from presenter: UIViewController,
        onFinished: ((Bool) -> Void)? = nil
    ) {
        if !storage.hasPrivacyPin() {
            PrivacyPinViewController.present(
                from: presenter,
                mode: .setup,
                pinLength: 4,
                allowsBiometrics: false,
                autoPromptBiometrics: false
            ) { [weak self, weak presenter] result in
                guard let self = self else { return }
                if case .created(let pin) = result {
                    try? self.storage.setPrivacyPin(pin)
                    self.performPrivacyUnlockWithCeremony(from: presenter, onFinished: onFinished)
                } else {
                    onFinished?(false)
                }
            }
            return
        }

        let pinLen = storage.privacyPinExpectedLength()
        PrivacyPinViewController.present(
            from: presenter,
            mode: .verify,
            pinLength: min(max(pinLen, 4), 6),
            allowsBiometrics: isBiometricUnlockEnabled && BiometricPrivacyAuth.isBiometricAvailable(),
            autoPromptBiometrics: isBiometricUnlockEnabled,
            verifyHandler: { [weak self] candidate in
                self?.storage.verifyPrivacyPin(candidate) ?? false
            }
        ) { [weak self, weak presenter] result in
            guard let self = self else { return }
            switch result {
            case .verified, .biometricUnlocked:
                self.performPrivacyUnlockWithCeremony(from: presenter, onFinished: onFinished)
            default:
                onFinished?(false)
            }
        }
    }

    public func unlockPrivacySpace() {
        storage.setActiveSpace(isPrivate: true)
        isPrivacySpaceUnlocked = true
        cachedDepotSwitchByKey.removeAll()
        activeSiteHomeVideos = []
        activeSite = nil
        cmsClient.clearDetailCaches()
        reloadConfig(postNotification: false)
        applyStoredTheme(animated: true)
        _ = syncAllNetdiskCredentials()
        NotificationCenter.default.post(name: .marcoPrivacyDidChange, object: self)
        NotificationCenter.default.post(name: .marcoSiteDidChange, object: self)
        NotificationCenter.default.post(
            name: .marcoStateDidChange,
            object: self,
            userInfo: ["netdiskCountRefreshed": true]
        )
        NotificationCenter.default.post(name: .marcoThemeDidChange, object: self)
    }

    public func lockPrivacySpace() {
        let wasUnlocked = isPrivacySpaceUnlocked
        let storageWasPrivate = storage.isPrivateSpaceActive
        storage.setActiveSpace(isPrivate: false)
        isPrivacySpaceUnlocked = false
        cachedDepotSwitchByKey.removeAll()
        activeSiteHomeVideos = []
        if wasUnlocked || storageWasPrivate || activeSite?.isEffectivelyPrivate == true {
            activeSite = nil
        }
        cmsClient.clearDetailCaches()
        PosterImageLoader.shared.purgePrivateMemoryCache()
        StylizedTitleLogoService.shared.purgePrivateMemoryCache()
        guard wasUnlocked || storageWasPrivate else {
            return
        }
        reloadConfig(postNotification: false)
        applyStoredTheme(animated: true)
        _ = syncAllNetdiskCredentials()
        NotificationCenter.default.post(name: .marcoPrivacyDidChange, object: self)
        NotificationCenter.default.post(name: .marcoSiteDidChange, object: self)
        NotificationCenter.default.post(
            name: .marcoStateDidChange,
            object: self,
            userInfo: ["netdiskCountRefreshed": true]
        )
        NotificationCenter.default.post(name: .marcoThemeDidChange, object: self)
    }

    // MARK: - Privacy Space One-Click Import Outer Settings

    @MainActor
    @discardableResult
    public func importOuterSettingsIntoPrivacySpace(
        scope: PrivacyOuterImportScope
    ) throws -> PrivacyOuterImportResult {
        let result = try storage.importOuterSettingsIntoPrivacySpace(scope: scope)
        applyStoredTheme(animated: true)
        reloadConfig(postNotification: false)
        _ = syncAllNetdiskCredentials()
        NotificationCenter.default.post(
            name: .marcoStateDidChange,
            object: self,
            userInfo: ["netdiskCountRefreshed": true]
        )
        NotificationCenter.default.post(name: .marcoSiteDidChange, object: self)
        NotificationCenter.default.post(name: .marcoThemeDidChange, object: self)
        return result
    }

    @MainActor
    public func presentImportOuterSettingsSheet(
        from presenter: UIViewController,
        sourceView: UIView? = nil,
        onCompleted: ((PrivacyOuterImportResult) -> Void)? = nil
    ) {
        let host = MarcoModalPresenter.topPresenter(from: presenter)
        let sheet = UIAlertController(
            title: "一键读取外部空间设置",
            message: "将外部正常空间的配置深拷贝到隐私空间，读取后在隐私空间内的任何修改均保持独立，绝不影响外部空间。",
            preferredStyle: .actionSheet
        )
        if let popover = sheet.popoverPresentationController {
            let anchor: UIView? = sourceView ?? presenter.viewIfLoaded ?? host.view
            popover.sourceView = anchor
            popover.sourceRect = anchor?.bounds ?? CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = [.up, .down]
        }

        let executeScope: (PrivacyOuterImportScope) -> Void = { [weak self, weak presenter] scope in
            guard let self = self else { return }
            do {
                let result = try self.importOuterSettingsIntoPrivacySpace(scope: scope)
                MarcoHaptics.success()
                onCompleted?(result)
                guard let currentPresenter = presenter else { return }
                let doneTitle = scope == .resetPrivacyDefaults ? "已恢复隐私空间默认设置" : "已读取外部空间设置"
                let doneMessage = self.formatOuterImportConfirmationMessage(for: result)
                let confirm = UIAlertController(title: doneTitle, message: doneMessage, preferredStyle: .alert)
                confirm.addAction(UIAlertAction(title: "好的", style: .default))
                MarcoModalPresenter.topPresenter(from: currentPresenter).present(confirm, animated: true)
            } catch {
                MarcoHaptics.error()
                guard let currentPresenter = presenter else { return }
                let errAlert = UIAlertController(
                    title: "读取外部设置失败",
                    message: error.localizedDescription,
                    preferredStyle: .alert
                )
                errAlert.addAction(UIAlertAction(title: "好的", style: .default))
                MarcoModalPresenter.topPresenter(from: currentPresenter).present(errAlert, animated: true)
            }
        }

        sheet.addAction(UIAlertAction(
            title: "一键读取全部外部设置（推荐 · 不含外部片源）",
            style: .default
        ) { _ in
            executeScope(.allSettingsOnly)
        })
        sheet.addAction(UIAlertAction(
            title: "读取全部外部设置 + 克隆外部片源与媒体库副本",
            style: .default
        ) { _ in
            executeScope(.allSettingsAndCloneSources)
        })
        sheet.addAction(UIAlertAction(
            title: "仅读取外部「外观与首页板块」设置",
            style: .default
        ) { _ in
            executeScope(.appearanceAndHomeOnly)
        })
        sheet.addAction(UIAlertAction(
            title: "仅读取外部「播放、弹幕与网盘授权」设置",
            style: .default
        ) { _ in
            executeScope(.playbackDanmuAndNetdiskOnly)
        })
        sheet.addAction(UIAlertAction(
            title: "恢复隐私空间默认设置",
            style: .destructive
        ) { _ in
            executeScope(.resetPrivacyDefaults)
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))

        host.present(sheet, animated: true)
    }

    private func formatOuterImportConfirmationMessage(for result: PrivacyOuterImportResult) -> String {
        if result.scope == .resetPrivacyDefaults {
            return "已恢复隐私空间默认的外观、首页、播放、弹幕与独立网盘设置，外部正常空间不受任何影响。"
        }
        var details: [String] = []
        if result.copiedNetdiskCount > 0 {
            details.append("网盘授权 \(result.copiedNetdiskCount) 个")
        }
        if result.copiedTmdbKey {
            details.append("TMDB 密钥")
        }
        if result.clonedSubscriptionCount > 0 {
            details.append("克隆片源订阅 \(result.clonedSubscriptionCount) 条")
        }
        if result.clonedLiveCount > 0 {
            details.append("克隆直播源 \(result.clonedLiveCount) 条")
        }
        if result.clonedMediaLibraryCount > 0 {
            details.append("克隆媒体库 \(result.clonedMediaLibraryCount) 个")
        }
        let base = "已读取外部空间设置，后续在隐私空间内的修改仍完全独立。"
        if details.isEmpty {
            return base
        }
        return "\(base)\n本次同步：\(details.joined(separator: " · "))"
    }

    // MARK: - AI Lab Passcode Management

    public var isAiLabUnlocked: Bool {
        guard let claims = cachedAiLabClaims else { return false }
        return !claims.isExpired
    }

    public func reloadAiLabClaims() {
        guard let data = try? storage.keychain.data(forAccount: AppAiLabPasscodeHelper.keychainAccount),
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty
        else {
            cachedAiLabClaims = nil
            return
        }
        switch AppAiLabPasscodeHelper.verify(token) {
        case .success(let claims):
            cachedAiLabClaims = claims
        case .failure:
            cachedAiLabClaims = nil
        }
    }

    public func unlockAiLab(passcode: String) -> Result<AiLabPasscodeClaims, MarcoError> {
        let verified = AppAiLabPasscodeHelper.verify(passcode)
        if case .success(let claims) = verified {
            try? storage.keychain.setData(Data(claims.rawToken.utf8), forAccount: AppAiLabPasscodeHelper.keychainAccount)
            cachedAiLabClaims = claims
            NotificationCenter.default.post(name: .marcoStateDidChange, object: self)
        }
        return verified
    }

    public func clearAiLabPasscode() {
        try? storage.keychain.removeData(forAccount: AppAiLabPasscodeHelper.keychainAccount)
        cachedAiLabClaims = nil
        NotificationCenter.default.post(name: .marcoStateDidChange, object: self)
    }

    // MARK: - LAN Server Management & Deep Links

    public func freshLanServer() -> LanConfigServer {
        if lanServer.isExpired {
            lanServer.stop()
            lanServer = LanConfigServer(
                storage: storage,
                syncService: webDavSync,
                cmsClient: cmsClient
            )
            configureLanServerCallbacks(lanServer)
        }
        return lanServer
    }

    private func configureLanServerCallbacks(_ server: LanConfigServer) {
        server.onApplied = { _ in
            Task { @MainActor in
                AppStateStore.shared.reloadConfig()
            }
        }
        server.onWebDavBound = { _ in
            Task { @MainActor in
                NotificationCenter.default.post(name: .marcoStateDidChange, object: AppStateStore.shared)
            }
        }
    }

    /// Executes the full encrypted `marco-bind-box-v1` LAN / WebDAV QR bind protocol:
    /// 1. `GET parsed.bindUrl` and decrypt the peer's envelope via `WebdavBindCrypto.openJson`.
    /// 2. If peer returns `mode == "config"` with a valid HTTP(S) WebDAV URL, persist locally & run immediate `webDavSync.syncNow()`.
    /// 3. If peer returns `mode == "unconfigured"` and local WebDAV IS configured, seal local WebDAV config via `WebdavBindCrypto.sealJson` and `POST` to `parsed.bindUrl`.
    /// 4. Falls back to bidirectional LAN JSON sync against `parsed.syncUrl` when neither side has WebDAV configured or peer only exposes `/sync`.
    public func executeBindTarget(_ parsed: ParsedBindTarget) async throws -> String {
        let sessionCfg = URLSessionConfiguration.ephemeral
        sessionCfg.timeoutIntervalForRequest = 12
        sessionCfg.timeoutIntervalForResource = 20
        sessionCfg.httpShouldSetCookies = false
        let bindSession = URLSession(configuration: sessionCfg)

        guard let bindEndpoint = URL(string: parsed.bindUrl) else {
            throw MarcoError.invalidFormat("无效的加密绑定目标地址")
        }

        var getReq = URLRequest(url: bindEndpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        getReq.httpMethod = "GET"
        getReq.setValue("application/json", forHTTPHeaderField: "Accept")

        let (getData, getResp) = try await bindSession.marcoData(for: getReq)
        let status = (getResp as? HTTPURLResponse)?.statusCode ?? 0

        if status == 404 || status == 405 {
            return try await performLanPeerSync(syncUrlString: parsed.syncUrl, session: bindSession)
        }
        guard (200...299).contains(status) else {
            let errText = String(decoding: getData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw MarcoError.networkFailure(errText.isEmpty ? "对端绑定服务返回 HTTP \(status)" : errText)
        }

        let envelopeText = String(decoding: getData, as: UTF8.self)
        let decrypted: [String: Any]
        do {
            decrypted = try WebdavBindCrypto.openJson(key: parsed.key, envelopeJson: envelopeText)
        } catch {
            throw MarcoError.invalidFormat("加密绑定载荷验签或解密失败，请确认扫描了最新的二维码")
        }

        let mode = ((decrypted["mode"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if mode == "config" {
            let rawUrl = ((decrypted["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawUrl.isEmpty,
                  let validUrl = URL(string: rawUrl),
                  let scheme = validUrl.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  let host = validUrl.host,
                  !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                throw MarcoError.invalidFormat("对端返回的 WebDAV 地址无效")
            }

            var nextCfg = storage.loadWebDavConfig()
            nextCfg.url = rawUrl
            nextCfg.username = ((decrypted["username"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            nextCfg.password = (decrypted["password"] as? String) ?? ""
            if let auto = decrypted["auto"] as? Bool { nextCfg.autoSync = auto }
            if let syncSubs = decrypted["syncSubs"] as? Bool { nextCfg.syncSubscriptions = syncSubs }
            if let syncHist = decrypted["syncHistory"] as? Bool { nextCfg.syncHistory = syncHist }
            try storage.saveWebDavConfig(nextCfg)
            NotificationCenter.default.post(name: .marcoStateDidChange, object: self)

            do {
                let summary = try await webDavSync.syncNow()
                reloadConfig()
                return "已导入对端 WebDAV 配置并完成云同步（订阅 \(summary.subscriptionCount) · 收藏 \(summary.favoriteCount) · 历史 \(summary.historyCount)）"
            } catch {
                return "已导入对端 WebDAV 配置，但立即同步失败：\(error.localizedDescription)"
            }
        }

        if mode == "unconfigured" {
            let localCfg = storage.loadWebDavConfig()
            let localUrl = localCfg.url.trimmingCharacters(in: .whitespacesAndNewlines)
            if localCfg.isConfigured,
               let parsedLocal = URL(string: localUrl),
               let scheme = parsedLocal.scheme?.lowercased(),
               (scheme == "http" || scheme == "https"),
               !(parsedLocal.host ?? "").isEmpty
            {
                let outboundPayload: [String: Any] = [
                    "v": 1,
                    "type": "webdav_bind",
                    "mode": "config",
                    "url": localUrl,
                    "username": localCfg.username,
                    "password": localCfg.password,
                    "auto": localCfg.autoSync,
                    "syncSubs": localCfg.syncSubscriptions,
                    "syncHistory": localCfg.syncHistory,
                ]
                let sealedBody = try WebdavBindCrypto.sealJson(key: parsed.key, payload: outboundPayload)

                var postReq = URLRequest(url: bindEndpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
                postReq.httpMethod = "POST"
                postReq.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                postReq.setValue("application/json", forHTTPHeaderField: "Accept")
                postReq.httpBody = Data(sealedBody.utf8)

                let (postData, postResp) = try await bindSession.marcoData(for: postReq)
                let postStatus = (postResp as? HTTPURLResponse)?.statusCode ?? 0
                guard (200...299).contains(postStatus) else {
                    let errText = String(decoding: postData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    throw MarcoError.networkFailure(errText.isEmpty ? "推送 WebDAV 配置失败（HTTP \(postStatus)）" : errText)
                }

                let ackText = String(decoding: postData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if ackText.contains(WebdavBindCrypto.alg) {
                    _ = try WebdavBindCrypto.openJson(key: parsed.key, envelopeJson: ackText)
                }
                scheduleAutoSyncIfEnabled(delaySeconds: 0.5)
                return "已将本机 WebDAV 配置加密推送至对端设备，对端已绑定完成"
            }

            // Neither side has WebDAV configured — fall back to direct LAN bidirectional JSON sync.
            return try await performLanPeerSync(syncUrlString: parsed.syncUrl, session: bindSession)
        }

        // Unknown bind mode — attempt LAN sync endpoint fallback.
        return try await performLanPeerSync(syncUrlString: parsed.syncUrl, session: bindSession)
    }

    private func performLanPeerSync(syncUrlString: String, session: URLSession) async throws -> String {
        guard let syncUrl = URL(string: syncUrlString) else {
            throw MarcoError.invalidFormat("无效的局域网同步接口地址")
        }
        let outboundJson = try webDavSync.exportSyncPayload()
        var postReq = URLRequest(url: syncUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        postReq.httpMethod = "POST"
        postReq.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        postReq.setValue("application/json", forHTTPHeaderField: "Accept")
        postReq.httpBody = Data(outboundJson.utf8)

        let (data, resp) = try await session.marcoData(for: postReq)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0

        let responseJson: String
        if (200...299).contains(status) {
            responseJson = String(decoding: data, as: UTF8.self)
        } else if status == 405 {
            var getReq = URLRequest(url: syncUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            getReq.httpMethod = "GET"
            getReq.setValue("application/json", forHTTPHeaderField: "Accept")
            let (getData, getResp) = try await session.marcoData(for: getReq)
            let getStatus = (getResp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(getStatus) else {
                throw MarcoError.networkFailure("局域网同步失败（HTTP \(getStatus)）")
            }
            responseJson = String(decoding: getData, as: UTF8.self)
        } else {
            let errText = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw MarcoError.networkFailure(errText.isEmpty ? "局域网同步失败（HTTP \(status)）" : errText)
        }

        let merged = try webDavSync.mergeSyncPayload(responseJson)
        reloadConfig()
        return "已完成局域网点对点双向同步（订阅 \(merged.subscriptionCount) · 收藏 \(merged.favoriteCount) · 历史 \(merged.historyCount)）"
    }

    public func handleDeepLink(_ url: URL) async throws -> String? {
        if let parsed = WebdavBindCrypto.parseBindQrInput(url.absoluteString) {
            return try await executeBindTarget(parsed)
        }

        guard let scheme = url.scheme?.lowercased(), scheme == "marcomovie" else { return nil }
        let host = (url.host ?? "").lowercased()

        if host == "bind" || url.absoluteString.contains(WebdavBindCrypto.bindSchemeFragment) {
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let items = comps.queryItems
            {
                let webdavUrl = (items.first(where: { $0.name == "url" })?.value ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let user = (items.first(where: { $0.name == "user" || $0.name == "username" })?.value ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let pass = items.first(where: { $0.name == "pass" || $0.name == "password" })?.value ?? ""
                if !webdavUrl.isEmpty {
                    var cfg = storage.loadWebDavConfig()
                    cfg.url = webdavUrl
                    if !user.isEmpty { cfg.username = user }
                    if !pass.isEmpty { cfg.password = pass }
                    try storage.saveWebDavConfig(cfg)
                    NotificationCenter.default.post(name: .marcoStateDidChange, object: self)
                    do {
                        let summary = try await webDavSync.syncNow()
                        reloadConfig()
                        return "已通过链接绑定 WebDAV 并完成同步（订阅 \(summary.subscriptionCount) · 收藏 \(summary.favoriteCount) · 历史 \(summary.historyCount)）"
                    } catch {
                        return "已通过链接绑定 WebDAV 配置，但立即同步失败：\(error.localizedDescription)"
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Synthetic Playback Site & Locked CinemaPlayer Launch Contract

    public static func makeSyntheticPlaybackSite(
        key: String,
        name: String,
        api: String = "",
        isPrivate: Bool = false
    ) -> CmsSite {
        CmsSite(
            key: key,
            name: name,
            type: 1,
            api: api,
            isPrivate: isPrivate
        )
    }

    public func presentPlayer(
        from presenter: UIViewController,
        video: CmsVideo,
        site: CmsSite,
        lines: [CmsLine],
        initialLineIndex: Int = 0,
        initialEpisodeIndex: Int = 0,
        startPositionMs: Int = 0,
        isLive: Bool = false,
        liveChannelName: String? = nil,
        demoPreviewMode: Bool? = nil,
        sharedSession: MarcoSharedPlaybackSession? = nil,
        initialPresentationMode: CinemaPresentationMode = .landscapeCinema,
        aggregatedSources: [WorkSourceRef] = [],
        activeDepotIdentifier: String = "",
        onReturnToMiniDetail: ((MarcoSharedPlaybackSession) -> Void)? = nil
    ) {
        let effectiveDemo = demoPreviewMode ?? isSimulatorDemoMode
        let isPriv = site.isEffectivelyPrivate || isPrivacySpaceUnlocked
        let safeLines = lines.isEmpty ? video.lines : lines
        let safeLineIdx = min(max(0, initialLineIndex), max(0, safeLines.count - 1))
        let safeEpIdx: Int = {
            guard safeLineIdx < safeLines.count else { return 0 }
            return min(max(0, initialEpisodeIndex), max(0, safeLines[safeLineIdx].episodes.count - 1))
        }()

        let inheritedLiveChannels = isLive ? (sharedSession?.currentContext.liveFlatChannels ?? []) : []
        let inheritedLiveChannelIndex = isLive ? (sharedSession?.currentContext.liveChannelIndex ?? 0) : 0
        let inheritedLiveEpgUrls = isLive ? (sharedSession?.currentContext.liveEpgUrls ?? []) : []
        let resolvedDepotIdentifier = activeDepotIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (activeDepotOption(for: site)?.id ?? "")
            : activeDepotIdentifier

        let context = CinemaPlayerLaunchContext(
            video: video,
            site: site,
            lines: safeLines,
            initialLineIndex: safeLineIdx,
            initialEpisodeIndex: safeEpIdx,
            startPositionMs: Int64(max(0, startPositionMs)),
            isLive: isLive,
            isPrivate: isPriv,
            liveChannelName: liveChannelName,
            directStreamURL: nil,
            directHeaders: [:],
            demoPreviewMode: effectiveDemo,
            liveFlatChannels: inheritedLiveChannels,
            liveChannelIndex: inheritedLiveChannelIndex,
            liveEpgUrls: inheritedLiveEpgUrls,
            initialPresentationMode: initialPresentationMode,
            aggregatedSources: aggregatedSources,
            activeDepotIdentifier: resolvedDepotIdentifier
        )

        let player = CinemaPlayerViewController(
            context: context,
            cmsClient: cmsClient,
            storage: storage,
            danmuService: danmuService,
            castService: castService,
            onPlaybackStateChanged: { [weak self] lineIdx, epIdx, posMs, durMs in
                guard let self = self, !isLive, !effectiveDemo else { return }
                let resolvedLine = (lineIdx >= 0 && lineIdx < safeLines.count) ? safeLines[lineIdx] : nil
                let resolvedEp = (resolvedLine != nil && epIdx >= 0 && epIdx < resolvedLine!.episodes.count)
                    ? resolvedLine!.episodes[epIdx]
                    : nil
                let item = WatchHistoryItem(
                    site: site.key,
                    id: video.id,
                    title: video.title,
                    poster: video.poster,
                    line: resolvedLine?.name ?? "",
                    lineId: resolvedLine?.id ?? "",
                    episode: resolvedEp?.name ?? "",
                    episodeMediaId: WatchHistoryItem.mediaIdentityForUrl(resolvedEp?.url ?? ""),
                    subscriptionId: site.subscriptionId,
                    sourceKey: site.sourceKey,
                    sourceApi: site.sourceApi,
                    sourceExt: site.ext,
                    index: max(0, epIdx),
                    position: max(0, Int(posMs)),
                    duration: max(0, Int(durMs)),
                    updated: Int64(Date().timeIntervalSince1970 * 1000)
                )
                Task { @MainActor in
                    self.storage.upsertWatchHistory(item)
                    if isPriv {
                        NotificationCenter.default.post(name: .marcoStateDidChange, object: self)
                    } else {
                        self.notifyMutatedPublicData()
                    }
                }
            },
            sharedSession: sharedSession,
            initialPresentationMode: initialPresentationMode,
            onReturnToMiniDetail: onReturnToMiniDetail
        )
        player.modalPresentationStyle = .fullScreen
        MarcoModalPresenter.topPresenter(from: presenter).present(player, animated: true)
    }

    // MARK: - Download Progress Bridge

    private func handleDownloadProgress(_ event: DownloadProgressEvent) {
        latestDownloadProgress[event.taskId] = event
        NotificationCenter.default.post(name: .marcoDownloadsDidChange, object: event)
    }
}
