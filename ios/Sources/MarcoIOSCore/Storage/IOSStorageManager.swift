// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation
import Security

public protocol KeychainStoreProtocol: Sendable {
    func setData(_ data: Data, forAccount account: String) throws
    func data(forAccount account: String) throws -> Data?
    func removeData(forAccount account: String) throws
    func removeAllData() throws
}

public extension KeychainStoreProtocol {
    func removeAllData() throws {}
}

/// System Keychain store backed by Apple Security (`kSecClassGenericPassword`), with an automatic
/// AES-256-GCM encrypted container vault fallback when Keychain access lacks entitlements (`-34018`,
/// e.g. Apple Silicon Mac PlayCover / ad-hoc sideload / LiveContainer environments).
public final class SystemKeychainStore: KeychainStoreProtocol, @unchecked Sendable {
    public let service: String
    private let fallbackDirectory: URL?
    private let forceEncryptedFallback: Bool
    private let fallbackLock = NSLock()

    /// `errSecMissingEntitlement` (-34018) and `errSecNotAvailable` (-25291) as portable `OSStatus` literals.
    private static let statusMissingEntitlement: OSStatus = -34018
    private static let statusNotAvailable: OSStatus = -25291

    public init(
        service: String = "com.pilipala.marcomovie",
        fallbackDirectory: URL? = nil,
        forceEncryptedFallback: Bool = false
    ) {
        self.service = service
        self.fallbackDirectory = fallbackDirectory
        self.forceEncryptedFallback = forceEncryptedFallback
    }

    private static func shouldUseEncryptedFallback(for status: OSStatus) -> Bool {
        status == statusMissingEntitlement || status == statusNotAvailable
    }

    public func setData(_ data: Data, forAccount account: String) throws {
        if forceEncryptedFallback {
            try setFallbackData(data, forAccount: account)
            return
        }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if Self.shouldUseEncryptedFallback(for: updateStatus) {
            try setFallbackData(data, forAccount: account)
            return
        }
        if updateStatus == errSecItemNotFound {
            var insertQuery = baseQuery
            for (k, v) in attributesToUpdate { insertQuery[k] = v }
            let addStatus = SecItemAdd(insertQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                return
            }
            if Self.shouldUseEncryptedFallback(for: addStatus) {
                try setFallbackData(data, forAccount: account)
                return
            }
            throw MarcoError.storageError("Keychain write failed (\(addStatus))")
        }
        throw MarcoError.storageError("Keychain update failed (\(updateStatus))")
    }

    public func data(forAccount account: String) throws -> Data? {
        if forceEncryptedFallback {
            return try readFallbackData(forAccount: account)
        }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
            result = nil
            status = SecItemCopyMatching(query as CFDictionary, &result)
        }
        if status == errSecSuccess {
            return result as? Data
        }
        if status == errSecItemNotFound {
            if let fallback = try? readFallbackData(forAccount: account) {
                return fallback
            }
            return nil
        }
        if Self.shouldUseEncryptedFallback(for: status) {
            return try readFallbackData(forAccount: account)
        }
        throw MarcoError.storageError("Keychain read failed (\(status))")
    }

    public func removeData(forAccount account: String) throws {
        if forceEncryptedFallback {
            try removeFallbackData(forAccount: account)
            return
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        var syncQuery = query
        syncQuery[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        _ = SecItemDelete(syncQuery as CFDictionary)
        try? removeFallbackData(forAccount: account)
        if status == errSecSuccess || status == errSecItemNotFound || Self.shouldUseEncryptedFallback(for: status) {
            return
        }
        throw MarcoError.storageError("Keychain delete failed (\(status))")
    }

    public func removeAllData() throws {
        if forceEncryptedFallback {
            try removeAllFallbackData()
            return
        }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        let statusLocal = SecItemDelete(baseQuery as CFDictionary)
        var syncQuery = baseQuery
        syncQuery[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        let statusAny = SecItemDelete(syncQuery as CFDictionary)
        try? removeAllFallbackData()
        let okStatuses: Set<OSStatus> = [errSecSuccess, errSecItemNotFound]
        if okStatuses.contains(statusLocal) || okStatuses.contains(statusAny)
            || Self.shouldUseEncryptedFallback(for: statusLocal)
            || Self.shouldUseEncryptedFallback(for: statusAny)
        {
            return
        }
        throw MarcoError.storageError("Keychain purge failed (\(statusLocal)/\(statusAny))")
    }

    // MARK: - AES-256-GCM Local Vault Fallback (Apple Silicon Mac PlayCover / Ad-hoc / LiveContainer)

    private func resolvedVaultDirectory() throws -> URL {
        let dir: URL
        if let explicit = fallbackDirectory {
            dir = explicit
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            dir = base.appendingPathComponent("MarcoMovie", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func sanitizedServiceSlug() -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let cleaned = service.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let slug = String(cleaned)
        return slug.isEmpty ? "default" : slug
    }

    private func loadOrCreateVaultKeyLocked(in dir: URL) throws -> SymmetricKey {
        let keyUrl = dir.appendingPathComponent(".vault-key-\(sanitizedServiceSlug()).bin", isDirectory: false)
        if let existing = try? Data(contentsOf: keyUrl), existing.count == 32 {
            return SymmetricKey(data: existing)
        }
        let generated = SymmetricKey(size: .bits256)
        let raw = generated.withUnsafeBytes { Data($0) }
        try raw.write(to: keyUrl, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyUrl.path)
        return generated
    }

    private func vaultFileUrlLocked(in dir: URL) -> URL {
        dir.appendingPathComponent(".keychain-fallback-\(sanitizedServiceSlug()).enc", isDirectory: false)
    }

    private func loadFallbackDictionaryLocked(in dir: URL, key: SymmetricKey) throws -> [String: String] {
        let vaultUrl = vaultFileUrlLocked(in: dir)
        guard FileManager.default.fileExists(atPath: vaultUrl.path) else {
            return [:]
        }
        let ciphertext = try Data(contentsOf: vaultUrl)
        guard !ciphertext.isEmpty else { return [:] }
        let box = try AES.GCM.SealedBox(combined: ciphertext)
        let plaintext = try AES.GCM.open(box, using: key)
        return (try? JSONDecoder().decode([String: String].self, from: plaintext)) ?? [:]
    }

    private func saveFallbackDictionaryLocked(_ dict: [String: String], in dir: URL, key: SymmetricKey) throws {
        let vaultUrl = vaultFileUrlLocked(in: dir)
        let plaintext = try JSONEncoder().encode(dict)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else {
            throw MarcoError.storageError("Failed to seal local keychain vault")
        }
        try combined.write(to: vaultUrl, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultUrl.path)
    }

    private func setFallbackData(_ data: Data, forAccount account: String) throws {
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        let dir = try resolvedVaultDirectory()
        let key = try loadOrCreateVaultKeyLocked(in: dir)
        var dict = (try? loadFallbackDictionaryLocked(in: dir, key: key)) ?? [:]
        dict[account] = data.base64EncodedString()
        try saveFallbackDictionaryLocked(dict, in: dir, key: key)
    }

    private func readFallbackData(forAccount account: String) throws -> Data? {
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        let dir = try resolvedVaultDirectory()
        let vaultUrl = vaultFileUrlLocked(in: dir)
        guard FileManager.default.fileExists(atPath: vaultUrl.path) else {
            return nil
        }
        let key = try loadOrCreateVaultKeyLocked(in: dir)
        let dict = try loadFallbackDictionaryLocked(in: dir, key: key)
        guard let encoded = dict[account] else { return nil }
        return Data(base64Encoded: encoded)
    }

    private func removeFallbackData(forAccount account: String) throws {
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        let dir = try resolvedVaultDirectory()
        let vaultUrl = vaultFileUrlLocked(in: dir)
        guard FileManager.default.fileExists(atPath: vaultUrl.path) else {
            return
        }
        let key = try loadOrCreateVaultKeyLocked(in: dir)
        var dict = (try? loadFallbackDictionaryLocked(in: dir, key: key)) ?? [:]
        guard dict.removeValue(forKey: account) != nil else { return }
        try saveFallbackDictionaryLocked(dict, in: dir, key: key)
    }

    private func removeAllFallbackData() throws {
        fallbackLock.lock()
        defer { fallbackLock.unlock() }
        let dir = try resolvedVaultDirectory()
        let vaultUrl = vaultFileUrlLocked(in: dir)
        if FileManager.default.fileExists(atPath: vaultUrl.path) {
            try? FileManager.default.removeItem(at: vaultUrl)
        }
    }
}

/// Deterministic in-memory Keychain double for isolated CI and unit tests.
public final class InMemoryKeychainStore: KeychainStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [String: Data] = [:]

    public init(initial: [String: Data] = [:]) {
        self.records = initial
    }

    public func setData(_ data: Data, forAccount account: String) throws {
        lock.lock()
        records[account] = data
        lock.unlock()
    }

    public func data(forAccount account: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return records[account]
    }

    public func removeData(forAccount account: String) throws {
        lock.lock()
        records.removeValue(forKey: account)
        lock.unlock()
    }

    public func removeAllData() throws {
        lock.lock()
        records.removeAll()
        lock.unlock()
    }

    public func allAccounts() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(records.keys).sorted()
    }
}

/// Lossless `marco-movie-backup` (`MarcoMovie-1`) serializer interoperable with Android, Flutter, and tvOS.
public enum BackupCodec {
    public static let keySubscriptions = "saved_subscriptions"
    public static let keyWatchHistory = "watch_history"
    public static let keyFavorites = "favorites"
    public static let keySearchHistory = "global_search_history"
    public static let keySkipIntroSec = "skip_intro_sec"
    public static let keySkipOutroSec = "skip_outro_sec"
    public static let keyPlaySpeed = "play_speed"
    public static let keyAutoNext = "auto_next"
    public static let keyEpisodesDescending = "episodes_descending"
    public static let keyRepeatMode = "repeat_mode"
    public static let keySelectedSite = "selected_site"
    public static let keyPreferredSite = "preferred_site"
    public static let keyNetdiskQuality = "netdisk_quality"
    public static let keyPlayerKernel = "player_kernel"
    public static let keyAmbientTheme = "ambient_theme"
    public static let keyAmbientIntensity = "ambient_intensity"
    public static let keyAmbientPosterSync = "ambient_poster_sync"

    public static func encodeBackupJson(_ payload: BackupPayload) throws -> String {
        let publicSubs = payload.subscriptions.compactMap { $0.sanitizedForPublicExport() }
        let privateSubs = payload.subscriptions.filter { $0.isEffectivelyPrivate }
        let privateConfig = IOSStorageManager.buildOwnershipConfig(
            from: payload.subscriptions,
            knownPrivateSubscriptionIds: Set(privateSubs.map(\.id)),
            knownPrivateSiteKeys: [],
            ambiguousLegacyRawKeys: []
        )
        let safeWatchHistory = payload.watchHistory.filter { !privateConfig.isPrivateSiteKey($0.site) }
        let safeFavorites = payload.favorites.filter { !privateConfig.isPrivateSiteKey($0.site) }
        let safeSelectedSite = privateConfig.isPrivateSiteKey(payload.preferences.selectedSiteKey)
            ? ""
            : payload.preferences.selectedSiteKey
        let safePreferredSite = privateConfig.isPrivateSiteKey(payload.preferences.preferredSiteKey)
            ? ""
            : payload.preferences.preferredSiteKey

        let rawPrimary = !payload.rawConfig.isEmpty ? payload.rawConfig : (publicSubs.first?.rawContent ?? "")
        let primaryRawConfig = CmsParser.sanitizePublicRawConfig(rawPrimary)
        let primaryOrigin: String = {
            if !rawPrimary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && primaryRawConfig.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                return publicSubs.first?.url ?? ""
            }
            return !payload.origin.isEmpty ? payload.origin : (publicSubs.first?.url ?? "")
        }()

        let configField: Any = {
            let trimmed = primaryRawConfig.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return NSNull() }
            let cleaned = ConfigDecoder.stripJsonComments(ConfigDecoder.unpackConfigText(trimmed))
            if let jsonObj = try? JSONSerialization.jsonObject(with: Data(cleaned.utf8)) {
                return jsonObj
            }
            return trimmed
        }()

        let histJson = try stringifyJsonArray(safeWatchHistory.map { $0.toDictionary() })
        let favJson = try stringifyJsonArray(safeFavorites.map { $0.toDictionary() })
        let searchJson = try stringifyJsonArray(payload.searchHistory)

        var settings: [String: Any] = [
            keyWatchHistory: histJson,
            keyFavorites: favJson,
            keySearchHistory: searchJson,
            keySkipIntroSec: payload.preferences.skipIntroSec,
            keySkipOutroSec: payload.preferences.skipOutroSec,
            keyPlaySpeed: payload.preferences.playSpeed,
            keyAutoNext: payload.preferences.autoNext,
            keyEpisodesDescending: payload.preferences.episodesDescending,
            keyRepeatMode: payload.preferences.repeatMode,
            keySelectedSite: safeSelectedSite,
            keyPreferredSite: safePreferredSite,
            keyNetdiskQuality: payload.preferences.netdiskQuality,
            keyPlayerKernel: payload.preferences.playerKernel,
            keyAmbientTheme: payload.preferences.ambientTheme,
            keyAmbientIntensity: payload.preferences.ambientIntensity,
            keyAmbientPosterSync: payload.preferences.ambientPosterSync,
        ]
        if !publicSubs.isEmpty {
            settings[keySubscriptions] = publicSubs.map { $0.toDictionary() }
        }

        let root: [String: Any] = [
            "format": BackupPayload.backupFormat,
            "schema": BackupPayload.backupSchema,
            "version": BackupPayload.currentVersion,
            "exportedAt": payload.exportedAt,
            "origin": primaryOrigin,
            "config": configField,
            "settings": settings,
        ]
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    public static func isBackupPayload(_ rawText: String) -> Bool {
        let cleaned = ConfigDecoder.stripJsonComments(rawText)
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(cleaned.utf8))) as? [String: Any] else {
            return false
        }
        return (obj["format"] as? String) == BackupPayload.backupFormat
            || (obj["schema"] as? String) == BackupPayload.backupSchema
    }

    public static func decodeBackupJson(_ rawBackup: String) throws -> BackupPayload {
        let cleaned = ConfigDecoder.stripJsonComments(rawBackup)
        guard let decoded = (try? JSONSerialization.jsonObject(with: Data(cleaned.utf8))) as? [String: Any] else {
            throw MarcoError.invalidFormat("不是有效的 Marco Movie 备份文件")
        }
        let fmt = (decoded["format"] as? String) ?? ""
        let sch = (decoded["schema"] as? String) ?? ""
        guard fmt == BackupPayload.backupFormat || sch == BackupPayload.backupSchema else {
            throw MarcoError.invalidFormat("不是有效的 Marco Movie 备份文件")
        }

        let origin = ((decoded["origin"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let exportedAt = (decoded["exportedAt"] as? NSNumber)?.int64Value ?? Int64(Date().timeIntervalSince1970 * 1000)

        let rawConfigText: String
        if let rawField = decoded["config"], !(rawField is NSNull) {
            if let s = rawField as? String {
                rawConfigText = s.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if JSONSerialization.isValidJSONObject(rawField),
                      let d = try? JSONSerialization.data(withJSONObject: rawField)
            {
                rawConfigText = String(decoding: d, as: UTF8.self)
            } else {
                throw MarcoError.invalidFormat("备份中的配置字段格式无效")
            }
        } else {
            rawConfigText = ""
        }

        if !rawConfigText.isEmpty {
            _ = try CmsParser.parseConfig(rawConfigText, origin: origin)
        }

        let settings = (decoded["settings"] as? [String: Any]) ?? [:]
        let watchHistory = try parseRecordList(settings[keyWatchHistory]).map { dict -> WatchHistoryItem in
            try validateMediaRecord(dict)
            return WatchHistoryItem.fromDictionary(dict)
        }
        let favorites = try parseRecordList(settings[keyFavorites]).map { dict -> FavoriteItem in
            try validateMediaRecord(dict)
            return FavoriteItem.fromDictionary(dict)
        }
        let searchHistory = try parseStringList(settings[keySearchHistory])

        var subscriptions: [SubscriptionEntry] = []
        if let rawSubs = settings[keySubscriptions], !(rawSubs is NSNull) {
            guard let subArr = rawSubs as? [Any] else {
                throw MarcoError.invalidFormat("订阅列表格式无效")
            }
            var seenIds = Set<String>()
            for item in subArr {
                guard let map = item as? [String: Any] else {
                    throw MarcoError.invalidFormat("订阅条目格式无效")
                }
                let sub = SubscriptionEntry.fromDictionary(map)
                if sub.id.isEmpty || !seenIds.insert(sub.id).inserted || sub.isEffectivelyPrivate || sub.rawContent.isEmpty {
                    throw MarcoError.invalidFormat("常规备份包含无效订阅")
                }
                _ = try CmsParser.parseConfig(sub.rawContent, origin: sub.url)
                subscriptions.append(sub)
            }
        } else if !rawConfigText.isEmpty {
            let parsed = try CmsParser.parseConfig(rawConfigText, origin: origin)
            subscriptions.append(
                SubscriptionEntry(
                    id: "restored_primary",
                    name: "已恢复的订阅",
                    url: origin,
                    rawContent: rawConfigText,
                    siteCount: parsed.sites.count,
                    liveCount: parsed.lives.count,
                    updatedAt: exportedAt,
                    depots: parsed.depots
                )
            )
        }

        let prefs = PlaybackPreferences(
            skipIntroSec: (settings[keySkipIntroSec] as? NSNumber)?.intValue ?? 0,
            skipOutroSec: (settings[keySkipOutroSec] as? NSNumber)?.intValue ?? 0,
            playSpeed: (settings[keyPlaySpeed] as? NSNumber)?.doubleValue ?? 1.0,
            autoNext: (settings[keyAutoNext] as? Bool) ?? true,
            episodesDescending: (settings[keyEpisodesDescending] as? Bool) ?? false,
            repeatMode: (settings[keyRepeatMode] as? String) ?? "off",
            selectedSiteKey: (settings[keySelectedSite] as? String) ?? "",
            preferredSiteKey: (settings[keyPreferredSite] as? String) ?? "",
            netdiskQuality: (settings[keyNetdiskQuality] as? String) ?? "auto",
            playerKernel: (settings[keyPlayerKernel] as? String) ?? "range_proxy",
            ambientTheme: (settings[keyAmbientTheme] as? String) ?? "aurora",
            ambientIntensity: (settings[keyAmbientIntensity] as? String) ?? "standard",
            ambientPosterSync: (settings[keyAmbientPosterSync] as? Bool) ?? true
        )

        return BackupPayload(
            format: fmt.isEmpty ? BackupPayload.backupFormat : fmt,
            schema: sch.isEmpty ? BackupPayload.backupSchema : sch,
            version: (decoded["version"] as? NSNumber)?.intValue ?? BackupPayload.currentVersion,
            exportedAt: exportedAt,
            origin: origin,
            rawConfig: rawConfigText,
            subscriptions: subscriptions,
            watchHistory: watchHistory,
            favorites: favorites,
            searchHistory: searchHistory,
            preferences: prefs
        )
    }

    private static func stringifyJsonArray(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value)
        return String(decoding: data, as: UTF8.self)
    }

    private static func parseRecordList(_ raw: Any?) throws -> [[String: Any]] {
        guard let raw = raw, !(raw is NSNull) else { return [] }
        let decoded: Any
        if let s = raw as? String {
            guard let parsed = try? JSONSerialization.jsonObject(with: Data(s.utf8)) else {
                throw MarcoError.invalidFormat("备份记录 JSON 格式无效")
            }
            decoded = parsed
        } else {
            decoded = raw
        }
        guard let list = decoded as? [Any] else {
            throw MarcoError.invalidFormat("备份记录必须是列表")
        }
        return try list.map { elem in
            guard let dict = elem as? [String: Any] else {
                throw MarcoError.invalidFormat("备份记录条目格式无效")
            }
            return dict
        }
    }

    private static func parseStringList(_ raw: Any?) throws -> [String] {
        guard let raw = raw, !(raw is NSNull) else { return [] }
        let decoded: Any
        if let s = raw as? String {
            guard let parsed = try? JSONSerialization.jsonObject(with: Data(s.utf8)) else {
                throw MarcoError.invalidFormat("搜索记录 JSON 格式无效")
            }
            decoded = parsed
        } else {
            decoded = raw
        }
        guard let list = decoded as? [Any] else {
            throw MarcoError.invalidFormat("搜索记录必须是列表")
        }
        return try list.map { elem in
            guard let str = elem as? String else {
                throw MarcoError.invalidFormat("搜索记录格式无效")
            }
            return str
        }
    }

    private static func validateMediaRecord(_ dict: [String: Any]) throws {
        guard let site = dict["site"] as? String, !site.isEmpty,
              let id = dict["id"] as? String, !id.isEmpty
        else {
            throw MarcoError.invalidFormat("观看记录或收藏缺少来源及影片标识")
        }
        for field in ["position", "duration", "index", "updated"] where dict[field] != nil {
            guard let num = dict[field] as? NSNumber, num.doubleValue >= 0 else {
                throw MarcoError.invalidFormat("备份记录的 \(field) 无效")
            }
        }
    }
}

public struct WebDavConfig: Codable, Hashable, Sendable {
    public var url: String
    public var username: String
    public var password: String
    public var autoSync: Bool
    public var syncSubscriptions: Bool
    public var syncHistory: Bool
    public var syncDanmu: Bool
    public var lastSyncTimeMs: Int64
    public var lastSyncStatus: String
    public var lastDanmuSyncStatus: String

    private enum CodingKeys: String, CodingKey {
        case url, username, password, autoSync, syncSubscriptions, syncHistory
        case syncDanmu, lastSyncTimeMs, lastSyncStatus, lastDanmuSyncStatus
    }

    public init(
        url: String = "",
        username: String = "",
        password: String = "",
        autoSync: Bool = true,
        syncSubscriptions: Bool = true,
        syncHistory: Bool = true,
        syncDanmu: Bool = true,
        lastSyncTimeMs: Int64 = 0,
        lastSyncStatus: String = "",
        lastDanmuSyncStatus: String = ""
    ) {
        self.url = url
        self.username = username
        self.password = password
        self.autoSync = autoSync
        self.syncSubscriptions = syncSubscriptions
        self.syncHistory = syncHistory
        self.syncDanmu = syncDanmu
        self.lastSyncTimeMs = lastSyncTimeMs
        self.lastSyncStatus = lastSyncStatus
        self.lastDanmuSyncStatus = lastDanmuSyncStatus
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        self.username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        self.password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
        self.autoSync = try c.decodeIfPresent(Bool.self, forKey: .autoSync) ?? true
        self.syncSubscriptions = try c.decodeIfPresent(Bool.self, forKey: .syncSubscriptions) ?? true
        self.syncHistory = try c.decodeIfPresent(Bool.self, forKey: .syncHistory) ?? true
        self.syncDanmu = try c.decodeIfPresent(Bool.self, forKey: .syncDanmu) ?? true
        self.lastSyncTimeMs = try c.decodeIfPresent(Int64.self, forKey: .lastSyncTimeMs) ?? 0
        self.lastSyncStatus = try c.decodeIfPresent(String.self, forKey: .lastSyncStatus) ?? ""
        self.lastDanmuSyncStatus = try c.decodeIfPresent(String.self, forKey: .lastDanmuSyncStatus) ?? ""
    }

    public var isConfigured: Bool {
        !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct SpiderGatewayConfig: Codable, Hashable, Sendable {
    public var enabled: Bool
    public var baseUrl: String
    public var deviceName: String
    public var token: String

    public init(
        enabled: Bool = false,
        baseUrl: String = "",
        deviceName: String = "",
        token: String = ""
    ) {
        self.enabled = enabled
        self.baseUrl = baseUrl
        self.deviceName = deviceName
        self.token = token
    }

    public var normalizedBaseUrl: String {
        var trimmed = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let u = URL(string: trimmed),
              let scheme = u.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = u.host, !host.isEmpty
        else {
            return ""
        }
        return trimmed
    }

    public var isActive: Bool {
        enabled && !normalizedBaseUrl.isEmpty
    }
}

/// PBKDF2-SHA256 Privacy PIN hash & verification codec matching Flutter `StorageService` byte-for-byte.
/// Supports:
/// - `pbkdf2:sha256:<len>:<iterations>:<32-hex-salt>:<64-hex-hash>` (current)
/// - `sha256:<len>:<64-hex-sha256("mm_pin_v1:<pin>")>` (legacy Flutter)
/// - Plain 64-hex `sha256("<pin>")` (legacy tvOS)
public enum PrivacyPinCrypto {
    public static let defaultIterations = 100_000

    private static let pbkdf2Regex = try! NSRegularExpression(
        pattern: #"^pbkdf2:sha256:(?:(\d+):)?(\d+):([0-9a-fA-F]{32}):([0-9a-fA-F]{64})$"#
    )
    private static let legacySha256Regex = try! NSRegularExpression(
        pattern: #"^sha256:(\d+):([0-9a-fA-F]{64})$"#
    )

    public static func pbkdf2Sha256(
        password: Data,
        salt: Data,
        iterations: Int,
        keyLength: Int = 32
    ) -> Data {
        let symKey = SymmetricKey(data: password)
        var s1 = Data(salt)
        s1.append(contentsOf: [0x00, 0x00, 0x00, 0x01])
        var u = Data(HMAC<SHA256>.authenticationCode(for: s1, using: symKey))
        var result = [UInt8](u)
        if iterations > 1 {
            for _ in 1..<iterations {
                u = Data(HMAC<SHA256>.authenticationCode(for: u, using: symKey))
                u.withUnsafeBytes { rawBuf in
                    let ptr = rawBuf.bindMemory(to: UInt8.self)
                    for j in 0..<result.count {
                        result[j] ^= ptr[j]
                    }
                }
            }
        }
        return Data(result.prefix(keyLength))
    }

    public static func hashPin(_ pin: String, iterations: Int = defaultIterations) -> String {
        let trimmed = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        var saltBytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, 16, &saltBytes)
        return hashPinWithSalt(trimmed, salt: Data(saltBytes), iterations: iterations)
    }

    public static func hashPinWithSalt(_ trimmedPin: String, salt: Data, iterations: Int = defaultIterations) -> String {
        let derived = pbkdf2Sha256(password: Data(trimmedPin.utf8), salt: salt, iterations: iterations, keyLength: 32)
        let saltHex = salt.map { String(format: "%02x", $0) }.joined()
        let hashHex = derived.map { String(format: "%02x", $0) }.joined()
        return "pbkdf2:sha256:\(trimmedPin.count):\(iterations):\(saltHex):\(hashHex)"
    }

    public static func expectedLength(fromStored stored: String) -> Int {
        let s = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = NSRange(s.startIndex..., in: s)
        if let m = pbkdf2Regex.firstMatch(in: s, range: range),
           m.range(at: 1).location != NSNotFound,
           let r = Range(m.range(at: 1), in: s),
           let v = Int(s[r])
        {
            return min(max(v, 4), 8)
        }
        if let m = legacySha256Regex.firstMatch(in: s, range: range),
           let r = Range(m.range(at: 1), in: s),
           let v = Int(s[r])
        {
            return min(max(v, 4), 8)
        }
        return min(max(s.count, 4), 8)
    }

    public static func verify(input: String, stored: String) -> (matched: Bool, needsUpgrade: Bool) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !saved.isEmpty else { return (false, false) }

        let range = NSRange(saved.startIndex..., in: saved)
        if let m = pbkdf2Regex.firstMatch(in: saved, range: range) {
            if m.range(at: 1).location != NSNotFound,
               let lenR = Range(m.range(at: 1), in: saved),
               let expectedLen = Int(saved[lenR]),
               trimmed.count != expectedLen
            {
                return (false, false)
            }
            guard let iterR = Range(m.range(at: 2), in: saved),
                  let iterations = Int(saved[iterR]),
                  iterations >= 100_000, iterations <= 1_000_000,
                  let saltR = Range(m.range(at: 3), in: saved),
                  let hashR = Range(m.range(at: 4), in: saved),
                  let saltBytes = hexDecode(String(saved[saltR])),
                  let expectedBytes = hexDecode(String(saved[hashR]))
            else {
                return (false, false)
            }
            let derived = pbkdf2Sha256(password: Data(trimmed.utf8), salt: saltBytes, iterations: iterations, keyLength: 32)
            return (constantTimeEquals(derived, expectedBytes), false)
        }

        if let m = legacySha256Regex.firstMatch(in: saved, range: range),
           let lenR = Range(m.range(at: 1), in: saved),
           let hashR = Range(m.range(at: 2), in: saved),
           let expectedLen = Int(saved[lenR])
        {
            let expectedHex = String(saved[hashR]).lowercased()
            let actualHex = SHA256.hash(data: Data("mm_pin_v1:\(trimmed)".utf8))
                .map { String(format: "%02x", $0) }
                .joined()
            let ok = trimmed.count == expectedLen && constantTimeEquals(Data(actualHex.utf8), Data(expectedHex.utf8))
            return (ok, ok)
        }

        if saved.count == 64 && saved.allSatisfy({ $0.isHexDigit }) {
            let actualHex = SHA256.hash(data: Data(trimmed.utf8))
                .map { String(format: "%02x", $0) }
                .joined()
            let ok = constantTimeEquals(Data(actualHex.utf8), Data(saved.lowercased().utf8))
            return (ok, ok)
        }

        if saved.hasPrefix("pbkdf2:") || saved.hasPrefix("sha256:") || saved.contains(":") {
            return (false, false)
        }

        let ok = constantTimeEquals(Data(trimmed.utf8), Data(saved.utf8))
        return (ok, ok)
    }

    private static func constantTimeEquals(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) {
            diff |= x ^ y
        }
        return diff == 0
    }

    private static func hexDecode(_ hex: String) -> Data? {
        let chars = Array(hex.utf8)
        guard chars.count % 2 == 0 else { return nil }
        var out = Data(capacity: chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let hi = hexVal(chars[i]), let lo = hexVal(chars[i + 1]) else { return nil }
            out.append((hi << 4) | lo)
            i += 2
        }
        return out
    }

    private static func hexVal(_ b: UInt8) -> UInt8? {
        if b >= 0x30 && b <= 0x39 { return b - 0x30 }
        if b >= 0x41 && b <= 0x46 { return b - 0x41 + 10 }
        if b >= 0x61 && b <= 0x66 { return b - 0x61 + 10 }
        return nil
    }
}

/// Persistent iOS storage manager backed by `Application Support/MarcoMovie/`,
/// Apple Keychain (`com.pilipala.marcomovie`), and `UserDefaults`.
public final class IOSStorageManager: @unchecked Sendable {
    public static let shared = IOSStorageManager(purgeOrphanedKeychainIfFreshInstall: true)
    public static let installSentinelDefaultsKey = "marco_ios_install_sentinel_v1"
    public static let installSentinelFilename = ".install_sentinel_v1"

    private struct PrivacyAndIdentityMetadata: Codable, Sendable {
        var knownPrivateSubscriptionIds: [String] = []
        var knownPrivateSiteKeys: [String] = []
        var ambiguousLegacyRawKeys: [String] = []
        var transitionedToPrivateSubIds: [String]?
        var transitionedToPrivateSiteKeys: [String]?
    }

    private final class DirectoryPersistCoordinator: @unchecked Sendable {
        enum PendingOp: @unchecked Sendable {
            case write(@Sendable () -> Data?)
            case remove
        }

        let queue: DispatchQueue
        private let stateLock = NSLock()
        private var pendingOps: [String: (url: URL, op: PendingOp)] = [:]
        private var drainScheduled: Bool = false

        init(queue: DispatchQueue) {
            self.queue = queue
        }

        func enqueueWrite(url: URL, encoder: @escaping @Sendable () -> Data?) {
            let key = url.standardizedFileURL.path
            stateLock.lock()
            pendingOps[key] = (url, .write(encoder))
            let shouldSchedule = !drainScheduled
            if shouldSchedule {
                drainScheduled = true
            }
            stateLock.unlock()

            if shouldSchedule {
                queue.async { [weak self] in
                    self?.drainPending()
                }
            }
        }

        func enqueueRemove(url: URL) {
            let key = url.standardizedFileURL.path
            stateLock.lock()
            pendingOps[key] = (url, .remove)
            let shouldSchedule = !drainScheduled
            if shouldSchedule {
                drainScheduled = true
            }
            stateLock.unlock()

            if shouldSchedule {
                queue.async { [weak self] in
                    self?.drainPending()
                }
            }
        }

        func flushSync() {
            queue.sync {
                self.drainPending()
            }
        }

        func cancelPendingAndWaitSync() {
            stateLock.lock()
            pendingOps.removeAll()
            stateLock.unlock()
            queue.sync {
                self.stateLock.lock()
                self.pendingOps.removeAll()
                self.drainScheduled = false
                self.stateLock.unlock()
            }
        }

        private func drainPending() {
            while true {
                stateLock.lock()
                if pendingOps.isEmpty {
                    drainScheduled = false
                    stateLock.unlock()
                    return
                }
                let batch = pendingOps
                pendingOps.removeAll(keepingCapacity: true)
                stateLock.unlock()

                for (_, item) in batch {
                    switch item.op {
                    case .write(let encode):
                        guard let data = encode() else { continue }
                        let dir = item.url.deletingLastPathComponent()
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        try? data.write(to: item.url, options: [.atomic])
                    case .remove:
                        try? FileManager.default.removeItem(at: item.url)
                    }
                }
            }
        }
    }

    private static let persistQueueRegistryLock = NSLock()
    private static var persistQueuesByDir: [String: DispatchQueue] = [:]
    private static var persistCoordinatorsByDir: [String: DirectoryPersistCoordinator] = [:]

    private static let isSimVerifyLaunchMode: Bool = ProcessInfo.processInfo.arguments.contains("-MarcoSimVerifyMode")
    private static let knownMediaLibraryPrefixes: [String] = [
        "emby://",
        "jellyfin://",
        "plex://",
        "webdavlib://",
        "alist://",
        "smbnas://",
        "localfile://",
        "cloudlib://",
    ]

    private static func canonicalDirectoryKey(for directory: URL) -> String {
        directory.standardizedFileURL.path
    }

    private static func persistCoordinator(forDirectory directory: URL) -> DirectoryPersistCoordinator {
        let dirKey = canonicalDirectoryKey(for: directory)
        persistQueueRegistryLock.lock()
        defer { persistQueueRegistryLock.unlock() }
        if let existing = persistCoordinatorsByDir[dirKey] {
            return existing
        }
        let queue: DispatchQueue
        if let existingQueue = persistQueuesByDir[dirKey] {
            queue = existingQueue
        } else {
            let label = "com.pilipala.marcomovie.storage.persist.\(abs(dirKey.hashValue))"
            queue = DispatchQueue(label: label, qos: .utility)
            persistQueuesByDir[dirKey] = queue
        }
        let coordinator = DirectoryPersistCoordinator(queue: queue)
        persistCoordinatorsByDir[dirKey] = coordinator
        return coordinator
    }

    public static func flushPendingWrites(forDirectory directory: URL) {
        let dirKey = canonicalDirectoryKey(for: directory)
        persistQueueRegistryLock.lock()
        let coordinator = persistCoordinatorsByDir[dirKey]
        persistQueueRegistryLock.unlock()
        coordinator?.flushSync()
    }

    private static let accountWebDavSecret = "webdav_credentials_v1"
    private static let accountPrivacyPin = "privacy_pin_v2"
    private static let accountSpiderGatewaySecret = "spider_gateway_token_v1"
    private static let accountPrivateSpiderGatewaySecret = "private_spider_gateway_token_v1"
    private static let accountAiApiKey = "marco_ai_api_key_v1"
    private static let accountAiOAuthSession = "marco_ai_oauth_session_v1"
    private static let accountAiLabToken = "marco_ai_lab_token_v1"
    private static let accountDanmuAppSecret = "danmu_app_secret_v1"
    private static let accountPrivateDanmuAppSecret = "private_danmu_app_secret_v1"
    private static let tmdbApiKeyAccount = "marco_tmdb_api_key_v1"
    private static let privateTmdbApiKeyAccount = "private_marco_tmdb_api_key_v1"

    public static func privateNetdiskKeychainAccount(for normalizedKey: String) -> String {
        let clean = normalizedKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let canonical = NetdiskProvider.fromKey(clean)?.rawValue ?? clean
        return "private_netdisk_\(canonical)"
    }

    public static let maxSyncTombstones = 300
    public static let maxVideoSkipRecords = 500

    private let lock = NSRecursiveLock()
    private let stateLock = NSLock()
    private let keychainCacheLock = NSLock()
    private let persistCoordinator: DirectoryPersistCoordinator
    public let storageDirectory: URL
    public let documentsDirectory: URL
    public let keychain: KeychainStoreProtocol
    public let defaults: UserDefaults

    private var activeSpaceIsPrivate: Bool = false

    public var isPrivateSpaceActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return activeSpaceIsPrivate
    }

    public func setActiveSpace(isPrivate: Bool) {
        var changed = false
        stateLock.lock()
        if activeSpaceIsPrivate != isPrivate {
            activeSpaceIsPrivate = isPrivate
            changed = true
        }
        stateLock.unlock()
        if changed {
            bumpConfigVersion()
        }
    }

    private var keychainMemCache: [String: Data?] = [:]
    private var webDavConfigCache: WebDavConfig?
    private var webDavConfigLoaded: Bool = false

    private var parsedSubscriptionCache: [String: (fingerprint: String, parsed: CmsConfig)] = [:]
    private var configVersion: UInt64 = 1
    private var mergedConfigCache: (version: UInt64, isPrivate: Bool, config: CmsConfig)?

    private var subscriptionsCache: [SubscriptionEntry] = []
    private var favoritesCache: [FavoriteItem] = []
    private var privateFavoritesCache: [FavoriteItem] = []
    private var historyCache: [WatchHistoryItem] = []
    private var privateHistoryCache: [WatchHistoryItem] = []
    private var searchHistoryCache: [String] = []
    private var privateSearchHistoryCache: [String] = []
    private var preferencesCache = PlaybackPreferences()
    private var privatePreferencesCache = PlaybackPreferences()
    private var userProfileCache = UserProfile()
    private var privateUserProfileCache = UserProfile()
    private var tombstonesCache: [String: Int64] = [:]
    private var videoSkipRecordsCache: [String: VideoSkipRecord] = [:]
    private var privateVideoSkipRecordsCache: [String: VideoSkipRecord] = [:]
    private var standaloneLivesCache: [StandaloneLiveSource] = []
    private var siteOverridesCache: [String: SiteOverride] = [:]
    private var privateSiteOverridesCache: [String: SiteOverride] = [:]
    private var pickerSiteOrderCache: [String] = []
    private var privatePickerSiteOrderCache: [String] = []
    private var pickerRemovedSitesCache: [String] = []
    private var privatePickerRemovedSitesCache: [String] = []
    private var siteHealthResultsCache: [String: SiteHealthProbeResult] = [:]
    private var depotHealthResultsCache: [String: DepotHealthProbeResult] = [:]
    private var episodeScrapeOverridesCache: [String: EpisodeScrapeOverride] = [:]
    private var seriesScrapeOverridesCache: [String: SeriesScrapeOverride] = [:]
    private var danmuSettingsCache = DanmuSettings()
    private var privateDanmuSettingsCache = DanmuSettings()
    private var danmuAuthHintsCache: [String] = []
    private var danmuSyncDocCache = DanmuSourceSyncDocument()
    private var danmuSyncBaseDocCache: DanmuSourceSyncDocument?
    private var aiConfigCache = AiConfig()
    private var aiProfilesCache: [AiProviderProfile] = []
    private var aiUsageCache = AiUsageSummary()
    private var hasSavedAiUsageCache = false
    private var embyAccountsCache: [EmbyAccount] = []
    private var mediaLibraryAccountsCache: [MediaLibraryAccount] = []
    private var personalCloudAccountsCache: [PersonalCloudAccount] = []
    private var downloadTasksCache: [DownloadTask] = []
    private var spiderGatewayCache = SpiderGatewayConfig()
    private var privateSpiderGatewayCache = SpiderGatewayConfig()

    private var knownPrivateSubscriptionIdsCache: Set<String> = []
    private var knownPrivateSiteKeysCache: Set<String> = []
    private var ambiguousLegacyRawKeysCache: Set<String> = []
    private var transitionedToPrivateSubIdsCache: Set<String> = []
    private var transitionedToPrivateSiteKeysCache: Set<String> = []
    private var mutationVersionCounter: UInt64 = 0

    internal struct SyncStorageSnapshot: Sendable {
        let subscriptions: [SubscriptionEntry]
        let watchHistory: [WatchHistoryItem]
        let favorites: [FavoriteItem]
        let tombstones: [String: Int64]
        let embyAccounts: [EmbyAccount]
        let knownPrivateSubscriptionIds: Set<String>
        let knownPrivateSiteKeys: Set<String>
        let ambiguousLegacyRawKeys: Set<String>
        let transitionedToPrivateSubIds: Set<String>
        let transitionedToPrivateSiteKeys: Set<String>
        let version: UInt64
    }

    public init(
        storageDirectory: URL? = nil,
        keychain: KeychainStoreProtocol = SystemKeychainStore(),
        defaults: UserDefaults = .standard,
        documentsDirectory: URL? = nil,
        purgeOrphanedKeychainIfFreshInstall: Bool = false,
        legacyApplicationSupportDir: URL? = nil,
        legacyKeychain: KeychainStoreProtocol? = nil
    ) {
        let resolvedStorageDir: URL
        if let customDir = storageDirectory {
            resolvedStorageDir = customDir
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            resolvedStorageDir = appSupport.appendingPathComponent("MarcoMovie", isDirectory: true)
        }
        self.storageDirectory = resolvedStorageDir
        if let customDocs = documentsDirectory {
            self.documentsDirectory = customDocs
        } else {
            self.documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? resolvedStorageDir.deletingLastPathComponent()
        }
        self.keychain = keychain
        self.defaults = defaults
        self.persistCoordinator = Self.persistCoordinator(forDirectory: resolvedStorageDir)
        Self.flushPendingWrites(forDirectory: resolvedStorageDir)
        if purgeOrphanedKeychainIfFreshInstall {
            _ = self.purgeOrphanedKeychainIfFreshInstall(
                legacyApplicationSupportDir: legacyApplicationSupportDir,
                legacyKeychain: legacyKeychain,
                reloadAfterPurge: false
            )
        }
        loadFromDisk()
    }

    /// Detects a clean fresh install (or reinstall after deleting the app from iOS, where iOS wipes the
    /// sandbox container & `UserDefaults` but leaves Apple Keychain items orphaned) and purges stale
    /// Keychain credentials across both `com.pilipala.marcomovie` and `flutter_secure_storage_service`.
    ///
    /// Strictly preserves ALL Keychain credentials on every in-place overwrite upgrade (both existing
    /// native `0.8.0+` installs and legacy Flutter `<= 0.7.13` installs) by checking 6 container signals
    /// before deciding whether the sandbox is brand new.
    @discardableResult
    public func purgeOrphanedKeychainIfFreshInstall(
        legacyApplicationSupportDir: URL? = nil,
        legacyKeychain: KeychainStoreProtocol? = nil,
        reloadAfterPurge: Bool = true
    ) -> Bool {
        lock.lock()
        let isExisting = hasExistingInstallArtifactsLocked(
            legacyApplicationSupportDir: legacyApplicationSupportDir
        )
        if isExisting {
            stampInstallSentinelsLocked()
            lock.unlock()
            return false
        }

        // Confirmed fresh install / post-uninstall reinstall: wipe orphaned Keychain records across
        // both the native service and legacy Flutter secure storage so deleted-app netdisk cookies,
        // WebDAV credentials, AI keys, and tokens never resurrect automatically.
        try? keychain.removeAllData()
        let effectiveLegacyKeychain = legacyKeychain
            ?? SystemKeychainStore(service: LegacyFlutterMigrator.legacyFlutterKeychainService)
        try? effectiveLegacyKeychain.removeAllData()

        keychainCacheLock.lock()
        keychainMemCache.removeAll()
        webDavConfigCache = nil
        webDavConfigLoaded = false
        keychainCacheLock.unlock()

        stampInstallSentinelsLocked()
        lock.unlock()

        if reloadAfterPurge {
            loadFromDisk()
        }
        return true
    }

    private func hasExistingInstallArtifactsLocked(legacyApplicationSupportDir: URL?) -> Bool {
        let fm = FileManager.default
        // 1. Native install sentinel in UserDefaults (stamped on first launch of this fix or newer).
        if defaults.bool(forKey: Self.installSentinelDefaultsKey) {
            return true
        }
        // 2. Native install sentinel file inside Application Support/MarcoMovie/.
        if fm.fileExists(atPath: file(Self.installSentinelFilename).path) {
            return true
        }
        // 3. Existing native 0.8.0–0.8.7 install upgrading in-place (`LegacyFlutterMigrator` already ran).
        if defaults.bool(forKey: LegacyFlutterMigrator.migrationFlagKey) {
            return true
        }
        // 4. Existing native JSON data files inside Application Support/MarcoMovie/.
        if let entries = try? fm.contentsOfDirectory(atPath: storageDirectory.path),
           entries.contains(where: { $0.lowercased().hasSuffix(".json") })
        {
            return true
        }
        // 5. Existing legacy Flutter <= 0.7.13 install upgrading in-place (`flutter.*` SharedPreferences keys).
        if defaults.dictionaryRepresentation().keys.contains(where: { $0.hasPrefix("flutter.") }) {
            return true
        }
        // 6. Existing legacy Flutter data files inside Application Support/ or Application Support/data/.
        let appSupportRoot = legacyApplicationSupportDir ?? storageDirectory.deletingLastPathComponent()
        let legacyDataDir = appSupportRoot.appendingPathComponent("data", isDirectory: true)
        let legacyCandidateNames = [
            "subscriptions.json",
            "subscriptions.json.bak",
            "watch_history.json",
            "watch_history.json.bak",
            "secure_credentials.enc",
            "marco_downloads.json",
            "marco_downloads.json.bak",
        ]
        for name in legacyCandidateNames {
            if fm.fileExists(atPath: appSupportRoot.appendingPathComponent(name).path)
                || fm.fileExists(atPath: legacyDataDir.appendingPathComponent(name).path)
            {
                return true
            }
        }
        return false
    }

    private func stampInstallSentinelsLocked() {
        defaults.set(true, forKey: Self.installSentinelDefaultsKey)
        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        let sentinelUrl = file(Self.installSentinelFilename)
        if !FileManager.default.fileExists(atPath: sentinelUrl.path) {
            try? Data("v1\n".utf8).write(to: sentinelUrl, options: [.atomic])
        }
    }

    /// Synchronously drains all coalesced pending asynchronous writes for this storage directory.
    public func flushPendingDiskWrites() {
        persistCoordinator.flushSync()
    }

    // MARK: - Boot & Disk Loading

    public func loadFromDisk() {
        flushPendingDiskWrites()
        lock.lock()
        defer { lock.unlock() }

        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)

        subscriptionsCache = readCodable(from: file("subscriptions.json")) ?? []
        favoritesCache = readCodable(from: file("favorites.json")) ?? []
        privateFavoritesCache = readCodable(from: file("private_favorites.json")) ?? []
        historyCache = readCodable(from: file("history.json")) ?? []
        privateHistoryCache = readCodable(from: file("private_history.json")) ?? []
        searchHistoryCache = readCodable(from: file("search_history.json")) ?? []
        privateSearchHistoryCache = readCodable(from: file("private_search_history.json")) ?? []
        preferencesCache = readCodable(from: file("preferences.json")) ?? PlaybackPreferences()
        privatePreferencesCache = readCodable(from: file("private_preferences.json")) ?? PlaybackPreferences()
        userProfileCache = readCodable(from: file("user_profile.json")) ?? UserProfile()
        privateUserProfileCache = readCodable(from: file("private_user_profile.json")) ?? UserProfile()
        tombstonesCache = readCodable(from: file("tombstones.json")) ?? [:]
        videoSkipRecordsCache = readCodable(from: file("video_skip_records.json")) ?? [:]
        standaloneLivesCache = readCodable(from: file("standalone_lives.json")) ?? []
        siteOverridesCache = readCodable(from: file("site_overrides.json")) ?? [:]
        privateSiteOverridesCache = readCodable(from: file("private_site_overrides.json")) ?? [:]
        pickerSiteOrderCache = readCodable(from: file("picker_site_order.json")) ?? []
        privatePickerSiteOrderCache = readCodable(from: file("private_picker_site_order.json")) ?? []
        pickerRemovedSitesCache = readCodable(from: file("picker_removed_sites.json")) ?? []
        privatePickerRemovedSitesCache = readCodable(from: file("private_picker_removed_sites.json")) ?? []
        siteHealthResultsCache = readCodable(from: file("site_health_results.json")) ?? [:]
        depotHealthResultsCache = readCodable(from: file("depot_health_results.json")) ?? [:]
        episodeScrapeOverridesCache = readCodable(from: file("episode_scrape_overrides.json")) ?? [:]
        seriesScrapeOverridesCache = readCodable(from: file("series_scrape_overrides.json")) ?? [:]
        danmuSettingsCache = readCodable(from: file("danmu_settings.json")) ?? DanmuSettings()
        if let secret = cachedKeychainString(forAccount: Self.accountDanmuAppSecret), !secret.isEmpty {
            danmuSettingsCache.appSecret = secret
        }
        privateDanmuSettingsCache = readCodable(from: file("private_danmu_settings.json")) ?? DanmuSettings()
        if let privSecret = cachedKeychainString(forAccount: Self.accountPrivateDanmuAppSecret), !privSecret.isEmpty {
            privateDanmuSettingsCache.appSecret = privSecret
        }
        danmuAuthHintsCache = readCodable(from: file("danmu_auth_hints.json")) ?? []
        danmuSyncDocCache = readCodable(from: file("danmu_sync_doc.json")) ?? DanmuSourceSyncDocument()
        danmuSyncBaseDocCache = readCodable(from: file("danmu_sync_base.json"))
        aiConfigCache = readCodable(from: file("ai_config.json")) ?? AiConfig()
        aiProfilesCache = readCodable(from: file("ai_profiles.json")) ?? []
        if let loadedUsage: AiUsageSummary = readCodable(from: file("ai_usage.json")) {
            aiUsageCache = loadedUsage
            hasSavedAiUsageCache = true
        } else {
            aiUsageCache = AiUsageSummary()
            hasSavedAiUsageCache = false
        }
        embyAccountsCache = readCodable(from: file("emby_accounts.json")) ?? []
        mediaLibraryAccountsCache = readCodable(from: file("media_library_accounts.json")) ?? []
        personalCloudAccountsCache = readCodable(from: file("personal_cloud_accounts.json")) ?? []
        let loadedDownloads: [DownloadTask] = readCodable(from: file("downloads.json")) ?? []
        downloadTasksCache = loadedDownloads.map { task in
            var copy = task
            copy.filePath = Self.remapSandboxFilePath(copy.filePath, currentDocumentsDir: documentsDirectory)
            return copy
        }
        spiderGatewayCache = readCodable(from: file("spider_gateway.json")) ?? SpiderGatewayConfig()
        if let tok = cachedKeychainString(forAccount: Self.accountSpiderGatewaySecret), !tok.isEmpty {
            spiderGatewayCache.token = tok
        }
        privateSpiderGatewayCache = readCodable(from: file("private_spider_gateway.json")) ?? SpiderGatewayConfig()
        if let privTok = cachedKeychainString(forAccount: Self.accountPrivateSpiderGatewaySecret), !privTok.isEmpty {
            privateSpiderGatewayCache.token = privTok
        }

        if let meta: PrivacyAndIdentityMetadata = readCodable(from: file("privacy_meta.json")) {
            knownPrivateSubscriptionIdsCache = Set(meta.knownPrivateSubscriptionIds)
            knownPrivateSiteKeysCache = Set(meta.knownPrivateSiteKeys)
            ambiguousLegacyRawKeysCache = Set(meta.ambiguousLegacyRawKeys)
            transitionedToPrivateSubIdsCache = Set(meta.transitionedToPrivateSubIds ?? [])
            transitionedToPrivateSiteKeysCache = Set(meta.transitionedToPrivateSiteKeys ?? [])
        } else {
            knownPrivateSubscriptionIdsCache = []
            knownPrivateSiteKeysCache = []
            ambiguousLegacyRawKeysCache = []
            transitionedToPrivateSubIdsCache = []
            transitionedToPrivateSiteKeysCache = []
        }
        parsedSubscriptionCache.removeAll()
        bumpConfigVersionLocked()
        syncMetadataTrackersLocked()
    }

    // MARK: - Subscriptions & Ownership Config

    public func subscriptions() -> [SubscriptionEntry] {
        lock.lock()
        defer { lock.unlock() }
        return subscriptionsCache
    }

    public func saveSubscriptions(_ entries: [SubscriptionEntry]) {
        lock.lock()
        defer { lock.unlock() }
        let previousSubs = subscriptionsCache
        syncMetadataTrackersLocked(additionalSubs: previousSubs)
        for nextSub in entries where !nextSub.id.isEmpty && nextSub.isEffectivelyPrivate {
            if let prev = previousSubs.first(where: { $0.id == nextSub.id }), !prev.isEffectivelyPrivate {
                transitionedToPrivateSubIdsCache.insert(nextSub.id)
            }
        }
        subscriptionsCache = entries
        pruneParsedSubscriptionCacheLocked()
        syncMetadataTrackersLocked(additionalSubs: previousSubs)
        mutationVersionCounter &+= 1
        bumpConfigVersionLocked()
        writeCodableAtomically(subscriptionsCache, to: file("subscriptions.json"))
        persistPrivacyMetaLocked()
    }

    @discardableResult
    public func upsertSubscription(
        id existingTargetId: String? = nil,
        name: String,
        url: String,
        rawContent: String,
        group: String? = nil,
        isPrivate: Bool? = nil,
        enabled: Bool? = nil,
        warehouseUrl: String = "",
        activeDepotUrl: String = "",
        activeDepotName: String = "",
        depots: [CmsDepot]? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> (entry: SubscriptionEntry, config: CmsConfig) {
        let cleanUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanWarehouse = warehouseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDepotUrl = activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDepotName = activeDepotName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTargetId = existingTargetId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let explicitGroup = group?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let groupImpliesPrivate = explicitGroup.contains("隐私") || explicitGroup.contains("私密")

        lock.lock()
        let targetById: SubscriptionEntry? = !cleanTargetId.isEmpty
            ? subscriptionsCache.first(where: { $0.id == cleanTargetId })
            : nil
        let targetEffectivePrivate: Bool = {
            if let explicitPriv = isPrivate {
                return explicitPriv || groupImpliesPrivate
            }
            if let byId = targetById {
                return byId.isEffectivelyPrivate || groupImpliesPrivate
            }
            return groupImpliesPrivate
        }()
        let existingSnapshot: SubscriptionEntry? = {
            if let byId = targetById {
                return byId
            }
            if !cleanWarehouse.isEmpty,
               let byWh = subscriptionsCache.first(where: {
                   $0.isEffectivelyPrivate == targetEffectivePrivate
                       && ($0.warehouseUrl == cleanWarehouse || $0.url == cleanWarehouse)
               })
            {
                return byWh
            }
            if !cleanUrl.isEmpty,
               let byUrl = subscriptionsCache.first(where: {
                   $0.isEffectivelyPrivate == targetEffectivePrivate && $0.url == cleanUrl
               })
            {
                return byUrl
            }
            return nil
        }()
        let existingIdsSnapshot = Set(subscriptionsCache.map(\.id))
        lock.unlock()

        let effectiveGroup: String = {
            if !explicitGroup.isEmpty {
                return explicitGroup
            }
            if let prev = existingSnapshot?.group.trimmingCharacters(in: .whitespacesAndNewlines), !prev.isEmpty {
                return prev
            }
            return targetEffectivePrivate ? "隐私空间" : "默认分组"
        }()
        let effectivePrivate = (isPrivate ?? existingSnapshot?.isEffectivelyPrivate ?? false)
            || effectiveGroup.contains("隐私")
            || effectiveGroup.contains("私密")
        let effectiveEnabled = enabled ?? existingSnapshot?.enabled ?? true
        let effectiveWarehouse = !cleanWarehouse.isEmpty ? cleanWarehouse : (existingSnapshot?.warehouseUrl ?? "")
        let effectiveActiveDepotUrl = !cleanDepotUrl.isEmpty ? cleanDepotUrl : (existingSnapshot?.activeDepotUrl ?? "")
        let effectiveActiveDepot = !cleanDepotName.isEmpty ? cleanDepotName : (existingSnapshot?.activeDepotName ?? "")

        let subId: String = {
            if let prevId = existingSnapshot?.id, !prevId.isEmpty { return prevId }
            if !cleanTargetId.isEmpty { return cleanTargetId }
            if effectivePrivate {
                let seedSource = !effectiveWarehouse.isEmpty
                    ? effectiveWarehouse
                    : (!cleanUrl.isEmpty ? cleanUrl : rawContent)
                if !seedSource.isEmpty {
                    let digest = SHA256.hash(data: Data(seedSource.utf8))
                        .map { String(format: "%02x", $0) }
                        .joined()
                    let deterministic = "priv_sub_\(digest.prefix(16))"
                    if !existingIdsSnapshot.contains(deterministic) {
                        return deterministic
                    }
                }
                return "priv_sub_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased())"
            }
            if let deterministic = WebDavSyncService.canonicalWireSubscriptionId(
                url: cleanUrl,
                rawContent: rawContent,
                warehouseUrl: effectiveWarehouse
            ), !existingIdsSnapshot.contains(deterministic) {
                return deterministic
            }
            return "sub_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10).lowercased())"
        }()

        let displayName: String = {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            if let prevName = existingSnapshot?.name.trimmingCharacters(in: .whitespacesAndNewlines), !prevName.isEmpty {
                return prevName
            }
            if !effectiveActiveDepot.isEmpty { return effectiveActiveDepot }
            if let host = URL(string: cleanUrl)?.host, !host.isEmpty { return host }
            return "iOS 订阅源"
        }()

        let effectiveOrigin = !effectiveActiveDepotUrl.isEmpty ? effectiveActiveDepotUrl : cleanUrl
        let parsed = try CmsParser.parseConfig(
            rawContent,
            origin: effectiveOrigin,
            defaultGroup: effectiveGroup,
            isPrivate: effectivePrivate,
            subscriptionId: subId,
            defaultName: displayName
        )

        lock.lock()
        defer { lock.unlock() }

        let existingIdx: Int? = {
            if !cleanTargetId.isEmpty, let idx = subscriptionsCache.firstIndex(where: { $0.id == cleanTargetId }) {
                return idx
            }
            if let snap = existingSnapshot, let idx = subscriptionsCache.firstIndex(where: { $0.id == snap.id }) {
                return idx
            }
            if !cleanWarehouse.isEmpty,
               let idx = subscriptionsCache.firstIndex(where: {
                   $0.isEffectivelyPrivate == effectivePrivate
                       && ($0.warehouseUrl == cleanWarehouse || $0.url == cleanWarehouse)
               })
            {
                return idx
            }
            if !cleanUrl.isEmpty,
               let idx = subscriptionsCache.firstIndex(where: {
                   $0.isEffectivelyPrivate == effectivePrivate && $0.url == cleanUrl
               })
            {
                return idx
            }
            return nil
        }()

        let rawDepots: [CmsDepot] = {
            if let explicitDepots = depots, !explicitDepots.isEmpty { return explicitDepots }
            if !parsed.depots.isEmpty { return parsed.depots }
            if let idx = existingIdx { return subscriptionsCache[idx].depots }
            return []
        }()
        let normalizedDepots = rawDepots.map { d in
            CmsDepot(
                name: d.name,
                url: d.url,
                subscriptionId: subId,
                isPrivate: effectivePrivate || d.isPrivate
            )
        }

        let effectiveFormat: String = {
            if !normalizedDepots.isEmpty || !effectiveWarehouse.isEmpty { return "多仓" }
            if let idx = existingIdx, !subscriptionsCache[idx].format.isEmpty {
                return subscriptionsCache[idx].format
            }
            return "JSON"
        }()

        let entry = SubscriptionEntry(
            id: subId,
            name: displayName,
            url: cleanUrl,
            group: effectiveGroup,
            format: effectiveFormat,
            isPrivate: effectivePrivate,
            enabled: effectiveEnabled,
            rawContent: rawContent,
            siteCount: parsed.sites.count,
            liveCount: parsed.lives.count,
            updatedAt: nowMs,
            warehouseUrl: effectiveWarehouse,
            activeDepotUrl: effectiveActiveDepotUrl,
            activeDepotName: effectiveActiveDepot,
            depots: normalizedDepots
        )

        let previousEntry = existingIdx.map { subscriptionsCache[$0] }
        if let prev = previousEntry, !prev.isEffectivelyPrivate && effectivePrivate && !subId.isEmpty {
            transitionedToPrivateSubIdsCache.insert(subId)
        }
        if let idx = existingIdx {
            subscriptionsCache[idx] = entry
        } else {
            subscriptionsCache.insert(entry, at: 0)
        }
        if !entry.rawContent.isEmpty {
            let origin = Self.subscriptionEffectiveOrigin(for: entry)
            let cacheKey = Self.subscriptionCacheKey(for: entry)
            let fp = Self.subscriptionParseFingerprint(for: entry, origin: origin)
            parsedSubscriptionCache[cacheKey] = (fp, parsed)
        }

        if effectiveEnabled,
           !effectivePrivate,
           preferencesCache.selectedSiteKey.isEmpty,
           let firstAvail = CspBridge.selectDefaultSite(from: parsed.publicAvailableSites)
        {
            preferencesCache.selectedSiteKey = CmsSite.canonicalScopedKey(
                rawKey: firstAvail.rawKey,
                subscriptionId: subId
            )
            writeCodableAtomically(preferencesCache, to: file("preferences.json"))
        } else if effectiveEnabled,
                  effectivePrivate,
                  privatePreferencesCache.selectedSiteKey.isEmpty,
                  let firstAvail = CspBridge.selectDefaultSite(from: parsed.privateAvailableSites)
        {
            privatePreferencesCache.selectedSiteKey = CmsSite.canonicalScopedKey(
                rawKey: firstAvail.rawKey,
                subscriptionId: subId
            )
            writeCodableAtomically(privatePreferencesCache, to: file("private_preferences.json"))
        }

        if !effectivePrivate {
            let syncKey = WebDavSyncService.canonicalSubscriptionSyncKey(
                url: entry.url,
                rawContent: entry.rawContent,
                warehouseUrl: entry.warehouseUrl
            )
            tombstonesCache.removeValue(forKey: "sub:\(syncKey)")
            writeCodableAtomically(tombstonesCache, to: file("tombstones.json"))
        }
        writeCodableAtomically(subscriptionsCache, to: file("subscriptions.json"))
        syncMetadataTrackersLocked(additionalSubs: previousEntry.map { [$0] } ?? [])
        persistPrivacyMetaLocked()
        mutationVersionCounter &+= 1
        bumpConfigVersionLocked()
        return (entry, parsed)
    }

    public func removeSubscription(id: String, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        lock.lock()
        defer { lock.unlock() }
        let removedTarget = subscriptionsCache.first(where: { $0.id == id })
        syncMetadataTrackersLocked(additionalSubs: removedTarget.map { [$0] } ?? [])
        if let target = removedTarget,
           (!target.rawContent.isEmpty || !target.url.isEmpty || !target.warehouseUrl.isEmpty),
           !target.isEffectivelyPrivate
        {
            let syncKey = WebDavSyncService.canonicalSubscriptionSyncKey(
                url: target.url,
                rawContent: target.rawContent,
                warehouseUrl: target.warehouseUrl
            )
            recordTombstoneLocked(key: "sub:\(syncKey)", timestampMs: max(nowMs, target.updatedAt + 1))
        }
        subscriptionsCache.removeAll { $0.id == id }
        pruneParsedSubscriptionCacheLocked()
        syncMetadataTrackersLocked(additionalSubs: removedTarget.map { [$0] } ?? [])
        mutationVersionCounter &+= 1
        bumpConfigVersionLocked()
        writeCodableAtomically(subscriptionsCache, to: file("subscriptions.json"))
        persistPrivacyMetaLocked()
    }

    /// Removes matching sub-depots (case-insensitive trimmed URL match) from a multi-depot subscription,
    /// protecting at least one remaining depot (preferring the active depot) so the subscription never
    /// becomes empty. Persists updated `subscriptions.json`, prunes stale depot health records, bumps
    /// `configVersion`, and reports whether the active depot was removed plus the first remaining fallback.
    public func removeDepots(
        urls depotUrlsToRemove: Set<String>,
        fromSubscriptionId subscriptionId: String,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> (updatedEntry: SubscriptionEntry, removedActiveDepot: Bool, fallbackDepot: CmsDepot?)? {
        lock.lock()
        defer { lock.unlock() }

        let cleanSubId = subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSubId.isEmpty,
              let idx = subscriptionsCache.firstIndex(where: { $0.id == cleanSubId })
        else {
            return nil
        }

        let entry = subscriptionsCache[idx]
        guard !entry.depots.isEmpty else {
            return nil
        }

        let normalizedTargets = Set(
            depotUrlsToRemove
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
        guard !normalizedTargets.isEmpty else {
            return (updatedEntry: entry, removedActiveDepot: false, fallbackDepot: entry.depots.first)
        }

        let activeNormalized = entry.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let activeNameClean = entry.activeDepotName.trimmingCharacters(in: .whitespacesAndNewlines)
        func isActiveDepot(_ depot: CmsDepot) -> Bool {
            let cleanUrl = depot.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !activeNormalized.isEmpty {
                return cleanUrl == activeNormalized
            }
            if !activeNameClean.isEmpty {
                return depot.name.trimmingCharacters(in: .whitespacesAndNewlines) == activeNameClean
            }
            return false
        }

        var remaining = entry.depots.filter { depot in
            let normalized = depot.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !normalizedTargets.contains(normalized)
        }

        // Never wipe every depot from a multi-depot subscription; keep the active depot (or first depot) protected.
        if remaining.isEmpty {
            if let protected = entry.depots.first(where: isActiveDepot) ?? entry.depots.first {
                remaining = [protected]
            }
        }

        let fallbackDepot = remaining.first
        guard remaining.count != entry.depots.count else {
            return (updatedEntry: entry, removedActiveDepot: false, fallbackDepot: fallbackDepot)
        }

        let hadActiveInDepots = entry.depots.contains(where: isActiveDepot)
        let stillHasActive = remaining.contains(where: isActiveDepot)
        let removedActiveDepot = (hadActiveInDepots && !stillHasActive)
            || (!activeNormalized.isEmpty
                && normalizedTargets.contains(activeNormalized)
                && !remaining.contains(where: {
                    $0.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == activeNormalized
                }))

        var updated = entry
        updated.depots = remaining
        updated.updatedAt = max(nowMs, entry.updatedAt + 1)
        subscriptionsCache[idx] = updated

        let remainingLower = Set(
            remaining.map { $0.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        )
        let removedLower = Set(
            entry.depots
                .map { $0.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !remainingLower.contains($0) }
        )
        if !removedLower.isEmpty && !depotHealthResultsCache.isEmpty {
            let beforeCount = depotHealthResultsCache.count
            depotHealthResultsCache = depotHealthResultsCache.filter { key, _ in
                !removedLower.contains(key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }
            if depotHealthResultsCache.count != beforeCount {
                writeCodableAtomically(depotHealthResultsCache, to: file("depot_health_results.json"))
            }
        }

        pruneParsedSubscriptionCacheLocked()
        syncMetadataTrackersLocked(additionalSubs: [entry])
        mutationVersionCounter &+= 1
        bumpConfigVersionLocked()
        writeCodableAtomically(subscriptionsCache, to: file("subscriptions.json"))
        persistPrivacyMetaLocked()
        return (updatedEntry: updated, removedActiveDepot: removedActiveDepot, fallbackDepot: fallbackDepot)
    }

    internal static func buildOwnershipConfig(
        from allSubsSnapshot: [SubscriptionEntry],
        standaloneLives: [StandaloneLiveSource] = [],
        siteOverrides: [String: SiteOverride] = [:],
        privateSiteOverrides: [String: SiteOverride] = [:],
        knownPrivateSubscriptionIds: Set<String>,
        knownPrivateSiteKeys: Set<String>,
        ambiguousLegacyRawKeys: Set<String>,
        parsedConfigLookup: ((SubscriptionEntry, String) -> CmsConfig?)? = nil
    ) -> CmsConfig {
        var allSites: [CmsSite] = []
        var allLives: [LiveSource] = []
        var allDepots: [CmsDepot] = []
        var allParses: [CmsParse] = []
        var allRules: [CmsSniffRule] = []
        var allAds: [String] = []
        var allOwners: [SiteOwnershipRecord] = []
        var privateSubIds = knownPrivateSubscriptionIds
        var publicSubIds = Set<String>()
        var unhydratedPublicSubIds = Set<String>()
        var primarySpider = ""
        var seenDepotUrls = Set<String>()
        var seenParseUrls = Set<String>()
        var seenAds = Set<String>()

        for live in standaloneLives where live.enabled {
            allLives.append(live.toLiveSource())
        }

        for sub in allSubsSnapshot {
            let subPriv = sub.isEffectivelyPrivate
            if !sub.id.isEmpty {
                if subPriv {
                    privateSubIds.insert(sub.id)
                } else {
                    publicSubIds.insert(sub.id)
                    if sub.rawContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        unhydratedPublicSubIds.insert(sub.id)
                    }
                    privateSubIds.remove(sub.id)
                }
            }

            if sub.enabled && !sub.rawContent.isEmpty {
                for d in sub.depots where seenDepotUrls.insert(d.url).inserted {
                    allDepots.append(CmsDepot(name: d.name, url: d.url, subscriptionId: sub.id, isPrivate: subPriv || d.isPrivate))
                }
            }

            let subOrigin = Self.subscriptionEffectiveOrigin(for: sub)
            guard !sub.rawContent.isEmpty,
                  let cfg = parsedConfigLookup?(sub, subOrigin) ?? (try? CmsParser.parseConfig(
                      sub.rawContent,
                      origin: subOrigin,
                      defaultGroup: sub.group,
                      isPrivate: subPriv,
                      subscriptionId: sub.id,
                      defaultName: sub.name
                  ))
            else {
                continue
            }

            var intraSubRawCounts: [String: Int] = [:]
            var scopedSites: [CmsSite] = []
            scopedSites.reserveCapacity(cfg.sites.count)
            for var site in cfg.sites {
                let originalRawKey = site.rawKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? site.key
                    : site.rawKey
                let occurrence = intraSubRawCounts[originalRawKey, default: 0]
                intraSubRawCounts[originalRawKey] = occurrence + 1
                let disambiguatedRaw = occurrence == 0 ? originalRawKey : "\(originalRawKey)#\(occurrence + 1)"
                let canonicalKey = CmsSite.canonicalScopedKey(rawKey: disambiguatedRaw, subscriptionId: sub.id)

                site.rawKey = originalRawKey
                site.key = canonicalKey
                site.subscriptionId = sub.id
                site.isPrivate = subPriv || site.isEffectivelyPrivate

                let initiallyPrivate = site.isEffectivelyPrivate
                let activeSpaceOverrides = initiallyPrivate ? privateSiteOverrides : siteOverrides
                var isHiddenByOverride = false
                if !activeSpaceOverrides.isEmpty,
                   let override = Self.resolveSiteOverride(for: site, in: activeSpaceOverrides)
                {
                    if override.hidden == true {
                        isHiddenByOverride = true
                    }
                    site = override.applyTo(site)
                    site.isPrivate = subPriv || site.isEffectivelyPrivate
                }
                if !initiallyPrivate && site.isEffectivelyPrivate && !privateSiteOverrides.isEmpty,
                   let privOverride = Self.resolveSiteOverride(for: site, in: privateSiteOverrides)
                {
                    if privOverride.hidden == true {
                        isHiddenByOverride = true
                    }
                    site = privOverride.applyTo(site)
                    site.isPrivate = true
                }

                allOwners.append(
                    SiteOwnershipRecord(
                        canonicalKey: canonicalKey,
                        rawKey: originalRawKey,
                        subscriptionId: sub.id,
                        subscriptionName: sub.name,
                        siteName: site.name,
                        isEnabled: sub.enabled,
                        isPrivate: site.isEffectivelyPrivate,
                        isSupported: site.supported,
                        unsupportedReason: site.unsupportedReason
                    )
                )
                if isHiddenByOverride {
                    continue
                }
                scopedSites.append(site)
            }

            guard sub.enabled else { continue }

            if primarySpider.isEmpty && !cfg.spider.isEmpty {
                primarySpider = cfg.spider
            }
            for d in cfg.depots where seenDepotUrls.insert(d.url).inserted {
                allDepots.append(CmsDepot(name: d.name, url: d.url, subscriptionId: sub.id, isPrivate: subPriv || d.isPrivate))
            }
            for p in cfg.parses where seenParseUrls.insert(p.url).inserted {
                allParses.append(p)
            }
            allRules.append(contentsOf: cfg.rules)
            for ad in cfg.ads where seenAds.insert(ad.lowercased()).inserted {
                allAds.append(ad)
            }
            allSites.append(contentsOf: scopedSites)
            for var live in cfg.lives {
                live.isPrivate = subPriv || live.isEffectivelyPrivate
                live.subscriptionId = sub.id
                if var plugin = live.plugin {
                    plugin.isPrivate = subPriv || plugin.isEffectivelyPrivate
                    plugin.subscriptionId = sub.id
                    live.plugin = plugin
                }
                allLives.append(live)
            }
        }

        return CmsConfig(
            sites: allSites,
            lives: allLives,
            depots: allDepots,
            parses: allParses,
            rules: allRules,
            ads: allAds,
            spider: primarySpider,
            siteOwners: allOwners,
            privateSubscriptionIds: privateSubIds,
            publicSubscriptionIds: publicSubIds,
            unhydratedPublicSubscriptionIds: unhydratedPublicSubIds,
            knownPrivateSiteKeys: knownPrivateSiteKeys,
            ambiguousLegacyRawKeys: ambiguousLegacyRawKeys
        )
    }

    private static func externalLibraryPrefix(for kind: MediaLibraryKind) -> String {
        switch kind {
        case .emby: return ExternalMediaLibraryDispatcher.embyPrefix
        case .jellyfin: return ExternalMediaLibraryDispatcher.jellyfinPrefix
        case .plex: return ExternalMediaLibraryDispatcher.plexPrefix
        case .webdav: return ExternalMediaLibraryDispatcher.webdavPrefix
        case .alist: return ExternalMediaLibraryDispatcher.alistPrefix
        case .smb2: return ExternalMediaLibraryDispatcher.smbPrefix
        case .local: return ExternalMediaLibraryDispatcher.localPrefix
        case .personalCloud: return ExternalMediaLibraryDispatcher.cloudPrefix
        }
    }

    public func mergedConfig() -> CmsConfig {
        buildMergedConfig(isPrivateActive: isPrivateSpaceActive, allowCache: true)
    }

    private func buildMergedConfig(isPrivateActive: Bool, allowCache: Bool) -> CmsConfig {
        lock.lock()
        if allowCache,
           let cached = mergedConfigCache,
           cached.version == configVersion,
           cached.isPrivate == isPrivateActive
        {
            lock.unlock()
            return cached.config
        }
        syncMetadataTrackersLocked()
        let capturedVersion = configVersion
        let allSubsSnapshot = subscriptionsCache
        let livesSnap = standaloneLivesCache
        let pubOverridesSnap = siteOverridesCache
        let pubRemovedSnap = pickerRemovedSitesCache
        let pubOrderSnap = pickerSiteOrderCache
        let privOverridesSnap = privateSiteOverridesCache
        let privRemovedSnap = privatePickerRemovedSitesCache
        let privOrderSnap = privatePickerSiteOrderCache
        let privSubs = knownPrivateSubscriptionIdsCache
        let privKeys = knownPrivateSiteKeysCache
        let ambigRaw = ambiguousLegacyRawKeysCache
        let embySnap = embyAccountsCache
        let mediaLibSnap = mediaLibraryAccountsCache
        let parsedCacheSnap = parsedSubscriptionCache
        lock.unlock()

        let loggedInDrives = loggedInNetdiskDrives(isPrivate: isPrivateActive)
        var newlyParsed: [String: (fingerprint: String, parsed: CmsConfig)] = [:]

        let rawConfig = Self.buildOwnershipConfig(
            from: allSubsSnapshot,
            standaloneLives: livesSnap,
            siteOverrides: pubOverridesSnap,
            privateSiteOverrides: privOverridesSnap,
            knownPrivateSubscriptionIds: privSubs,
            knownPrivateSiteKeys: privKeys,
            ambiguousLegacyRawKeys: ambigRaw,
            parsedConfigLookup: { sub, origin in
                let cacheKey = Self.subscriptionCacheKey(for: sub)
                let fp = Self.subscriptionParseFingerprint(for: sub, origin: origin)
                if let hit = parsedCacheSnap[cacheKey], hit.fingerprint == fp {
                    return hit.parsed
                }
                if let hit = newlyParsed[cacheKey], hit.fingerprint == fp {
                    return hit.parsed
                }
                guard let parsed = try? CmsParser.parseConfig(
                    sub.rawContent,
                    origin: origin,
                    defaultGroup: sub.group,
                    isPrivate: sub.isEffectivelyPrivate,
                    subscriptionId: sub.id,
                    defaultName: sub.name
                ) else {
                    return nil
                }
                newlyParsed[cacheKey] = (fp, parsed)
                return parsed
            }
        )

        var mergedSites = rawConfig.sites
        var mergedOwners = rawConfig.siteOwners
        var extraKnownPrivSites = rawConfig.knownPrivateSiteKeys
        var addedVirtualSite = false
        var seenSiteKeys = Set(mergedSites.map(\.key))
        var seenOwnerKeys = Set(mergedOwners.map(\.canonicalKey))
        func appendVirtualSite(_ site: CmsSite, ownerLabel: String) {
            guard !site.key.isEmpty, seenSiteKeys.insert(site.key).inserted else { return }
            let siteIsPriv = site.isEffectivelyPrivate
            mergedSites.append(site)
            addedVirtualSite = true
            if siteIsPriv {
                extraKnownPrivSites.insert(site.key)
                if !site.api.isEmpty {
                    extraKnownPrivSites.insert(site.api)
                }
            }
            if seenOwnerKeys.insert(site.key).inserted {
                mergedOwners.append(
                    SiteOwnershipRecord(
                        canonicalKey: site.key,
                        rawKey: site.rawKey,
                        subscriptionId: "",
                        subscriptionName: ownerLabel,
                        siteName: site.name,
                        isEnabled: true,
                        isPrivate: siteIsPriv,
                        isSupported: site.supported,
                        unsupportedReason: site.unsupportedReason
                    )
                )
            }
        }

        for acc in embySnap {
            let trimmedKey = acc.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty else { continue }
            let siteKey = "emby_\(trimmedKey)"
            let site = CmsSite(
                key: siteKey,
                rawKey: siteKey,
                name: acc.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Emby" : acc.label,
                type: 3,
                api: "\(ExternalMediaLibraryDispatcher.embyPrefix)\(trimmedKey)",
                searchable: true,
                group: acc.isPrivate ? "隐私媒体库" : "媒体库",
                isPrivate: acc.isPrivate
            )
            appendVirtualSite(site, ownerLabel: acc.isPrivate ? "隐私媒体库" : "媒体库")
        }

        for acc in mediaLibSnap {
            let trimmedKey = acc.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty else { continue }
            let siteKey = "\(acc.kind.rawValue)_\(trimmedKey)"
            let prefix = Self.externalLibraryPrefix(for: acc.kind)
            let site = CmsSite(
                key: siteKey,
                rawKey: siteKey,
                name: acc.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? acc.kind.displayName : acc.label,
                type: 3,
                api: "\(prefix)\(trimmedKey)",
                searchable: true,
                group: acc.isPrivate ? "隐私媒体库" : "媒体库",
                isPrivate: acc.isPrivate
            )
            appendVirtualSite(site, ownerLabel: acc.isPrivate ? "隐私媒体库" : "媒体库")
        }

        for driveKey in loggedInDrives {
            guard let provider = NetdiskProvider.fromKey(driveKey) else { continue }
            let siteKey = "cloudlib_\(provider.rawValue)"
            let site = CmsSite(
                key: siteKey,
                rawKey: siteKey,
                name: provider.displayName,
                type: 3,
                api: "\(ExternalMediaLibraryDispatcher.cloudPrefix)\(provider.rawValue)",
                searchable: false,
                group: isPrivateActive ? "隐私网盘" : "个人网盘",
                isPrivate: isPrivateActive
            )
            appendVirtualSite(site, ownerLabel: isPrivateActive ? "隐私网盘" : "个人网盘")
        }

        let combinedConfig: CmsConfig
        if addedVirtualSite {
            combinedConfig = CmsConfig(
                sites: mergedSites,
                lives: rawConfig.lives,
                depots: rawConfig.depots,
                parses: rawConfig.parses,
                rules: rawConfig.rules,
                ads: rawConfig.ads,
                spider: rawConfig.spider,
                siteOwners: mergedOwners,
                privateSubscriptionIds: rawConfig.privateSubscriptionIds,
                publicSubscriptionIds: rawConfig.publicSubscriptionIds,
                unhydratedPublicSubscriptionIds: rawConfig.unhydratedPublicSubscriptionIds,
                knownPrivateSiteKeys: extraKnownPrivSites,
                ambiguousLegacyRawKeys: rawConfig.ambiguousLegacyRawKeys
            )
        } else {
            combinedConfig = rawConfig
        }

        let finalConfig = Self.applyDualSpaceSiteOverrides(
            to: combinedConfig,
            publicOverrides: pubOverridesSnap,
            publicRemoved: pubRemovedSnap,
            publicOrder: pubOrderSnap,
            privateOverrides: privOverridesSnap,
            privateRemoved: privRemovedSnap,
            privateOrder: privOrderSnap
        )

        lock.lock()
        if !newlyParsed.isEmpty {
            for (k, v) in newlyParsed {
                parsedSubscriptionCache[k] = v
            }
            pruneParsedSubscriptionCacheLocked()
        }
        if allowCache && configVersion == capturedVersion {
            mergedConfigCache = (capturedVersion, isPrivateActive, finalConfig)
        }
        lock.unlock()

        return finalConfig
    }

    // MARK: - Bidirectional Site Key Normalization & Privacy Guard

    public static func equivalentSiteKeys(for site: CmsSite) -> Set<String> {
        var keys = Set<String>()
        func add(_ s: String) {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { keys.insert(trimmed) }
        }
        add(site.key)
        add(site.rawKey)
        add(site.sourceKey)
        let subId = site.subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = site.rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let src = site.sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subId.isEmpty {
            if !raw.isEmpty {
                add("\(raw)_\(subId)")
                add(CmsSite.canonicalScopedKey(rawKey: raw, subscriptionId: subId))
            }
            if !src.isEmpty {
                add("\(src)_\(subId)")
                add(CmsSite.canonicalScopedKey(rawKey: src, subscriptionId: subId))
            }
        }
        if let parsed = CmsSite.parseScopedKey(site.key) {
            add(parsed.rawKey)
            add("\(parsed.rawKey)_\(parsed.subscriptionId)")
            let baseRaw = stripIntraSubDisambiguator(parsed.rawKey)
            if baseRaw != parsed.rawKey && !baseRaw.isEmpty {
                add(baseRaw)
                add("\(baseRaw)_\(parsed.subscriptionId)")
                add(CmsSite.canonicalScopedKey(rawKey: baseRaw, subscriptionId: parsed.subscriptionId))
            }
        }
        return keys
    }

    private static func stripIntraSubDisambiguator(_ rawKey: String) -> String {
        guard let hashIdx = rawKey.lastIndex(of: "#") else { return rawKey }
        let suffix = rawKey[rawKey.index(after: hashIdx)...]
        guard !suffix.isEmpty, suffix.allSatisfy({ $0.isNumber }) else { return rawKey }
        let base = String(rawKey[..<hashIdx])
        return base.isEmpty ? rawKey : base
    }

    /// Bidirectional equivalence check comparing canonical scoped keys (`sub::<subId>::<rawKey>`),
    /// legacy suffixed keys (`<rawKey>_<subId>`), and bare raw keys (`<rawKey>`).
    public static func siteKeysEquivalent(_ a: String, _ b: String) -> Bool {
        let cleanA = a.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanB = b.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanA.isEmpty, !cleanB.isEmpty else { return false }
        if cleanA == cleanB { return true }

        let parsedA = CmsSite.parseScopedKey(cleanA)
        let parsedB = CmsSite.parseScopedKey(cleanB)

        if let pa = parsedA, let pb = parsedB {
            guard pa.subscriptionId == pb.subscriptionId else { return false }
            return pa.rawKey == pb.rawKey
                || stripIntraSubDisambiguator(pa.rawKey) == stripIntraSubDisambiguator(pb.rawKey)
        }
        if let pa = parsedA {
            let baseRaw = stripIntraSubDisambiguator(pa.rawKey)
            return cleanB == pa.rawKey
                || cleanB == baseRaw
                || cleanB == "\(pa.rawKey)_\(pa.subscriptionId)"
                || cleanB == "\(baseRaw)_\(pa.subscriptionId)"
        }
        if let pb = parsedB {
            let baseRaw = stripIntraSubDisambiguator(pb.rawKey)
            return cleanA == pb.rawKey
                || cleanA == baseRaw
                || cleanA == "\(pb.rawKey)_\(pb.subscriptionId)"
                || cleanA == "\(baseRaw)_\(pb.subscriptionId)"
        }
        return false
    }

    public func matchesSiteKey(_ storedKey: String, site: CmsSite) -> Bool {
        let clean = storedKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        if Self.equivalentSiteKeys(for: site).contains(clean) {
            return true
        }
        if Self.siteKeysEquivalent(clean, site.key) {
            return true
        }
        return false
    }

    public func resolveSite(matching key: String, in sites: [CmsSite]) -> CmsSite? {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if let exact = sites.first(where: { $0.key == clean }) {
            return exact
        }
        if let scopedOrSuffixed = sites.first(where: { site in
            guard !site.subscriptionId.isEmpty else { return false }
            let raw = site.rawKey
            let src = site.sourceKey
            return clean == "\(raw)_\(site.subscriptionId)"
                || clean == "\(src)_\(site.subscriptionId)"
                || clean == CmsSite.canonicalScopedKey(rawKey: raw, subscriptionId: site.subscriptionId)
                || clean == CmsSite.canonicalScopedKey(rawKey: src, subscriptionId: site.subscriptionId)
        }) {
            return scopedOrSuffixed
        }
        if let byRaw = sites.first(where: { $0.rawKey == clean || $0.sourceKey == clean }) {
            return byRaw
        }
        return sites.first(where: { matchesSiteKey(clean, site: $0) })
    }

    private static let jsonHexDigits: [Character] = [
        "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f",
    ]

    private static func jsonQuote(_ value: String, escapeSlashes: Bool) -> String {
        var needsEscape = false
        for scalar in value.unicodeScalars {
            let v = scalar.value
            if v < 0x20 || v == 0x22 || v == 0x5C || (escapeSlashes && v == 0x2F) {
                needsEscape = true
                break
            }
        }
        if !needsEscape {
            return "\"\(value)\""
        }
        var out = "\""
        out.reserveCapacity(value.utf8.count + 8)
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x22: out += "\\\""
            case 0x5C: out += "\\\\"
            case 0x2F: out += escapeSlashes ? "\\/" : "/"
            case 0x08: out += "\\b"
            case 0x0C: out += "\\f"
            case 0x0A: out += "\\n"
            case 0x0D: out += "\\r"
            case 0x09: out += "\\t"
            case 0x00..<0x20:
                let hi = Int((scalar.value >> 4) & 0xF)
                let lo = Int(scalar.value & 0xF)
                out += "\\u00"
                out.append(jsonHexDigits[hi])
                out.append(jsonHexDigits[lo])
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        out.append("\"")
        return out
    }

    private static func formatJsonTuple(_ a: String, _ b: String, _ c: String, escapeSlashes: Bool) -> String {
        "[\(jsonQuote(a, escapeSlashes: escapeSlashes)),\(jsonQuote(b, escapeSlashes: escapeSlashes)),\(jsonQuote(c, escapeSlashes: escapeSlashes))]"
    }

    public static func sitePickerIdentities(for site: CmsSite) -> [String] {
        var identities: [String] = []
        identities.reserveCapacity(16)
        var seen = Set<String>()
        seen.reserveCapacity(16)
        func add(_ value: String) {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty, seen.insert(clean).inserted {
                identities.append(clean)
            }
        }
        func addJsonTuple(_ subId: String, _ siteKey: String, _ api: String) {
            add(Self.formatJsonTuple(subId, siteKey, api, escapeSlashes: false))
            if subId.contains("/") || siteKey.contains("/") || api.contains("/") {
                add(Self.formatJsonTuple(subId, siteKey, api, escapeSlashes: true))
            }
        }

        add(site.key)
        addJsonTuple(site.subscriptionId, site.sourceKey, site.sourceApi)
        addJsonTuple(site.subscriptionId, site.rawKey, site.sourceApi)
        addJsonTuple(site.subscriptionId, site.key, site.sourceApi)
        addJsonTuple(site.subscriptionId, site.sourceKey, site.api)
        addJsonTuple(site.subscriptionId, site.key, site.api)
        if !site.subscriptionId.isEmpty {
            addJsonTuple(site.subscriptionId, "\(site.sourceKey)_\(site.subscriptionId)", site.sourceApi)
            addJsonTuple(site.subscriptionId, "\(site.rawKey)_\(site.subscriptionId)", site.sourceApi)
            add("\(site.rawKey)_\(site.subscriptionId)")
            add("\(site.sourceKey)_\(site.subscriptionId)")
            add(CmsSite.canonicalScopedKey(rawKey: site.rawKey, subscriptionId: site.subscriptionId))
        }
        add(site.rawKey)
        add(site.sourceKey)
        return identities
    }

    private static func matchesPickerIdentityKey(_ storedId: String, site: CmsSite, precomputed: Set<String>) -> Bool {
        let clean = storedId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        if precomputed.contains(clean) { return true }
        if clean.hasPrefix("["),
           let data = clean.data(using: .utf8),
           let arr = (try? JSONSerialization.jsonObject(with: data)) as? [String],
           arr.count == 3
        {
            let subId = arr[0]
            let key = arr[1]
            let api = arr[2]
            let subMatches = subId.isEmpty || subId == site.subscriptionId
            let keyMatches = key == site.key
                || key == site.rawKey
                || key == site.sourceKey
                || (!site.subscriptionId.isEmpty && (key == "\(site.rawKey)_\(site.subscriptionId)" || key == "\(site.sourceKey)_\(site.subscriptionId)"))
                || siteKeysEquivalent(key, site.key)
            let apiMatches = api.isEmpty || api == site.sourceApi || api == site.api
            return subMatches && keyMatches && apiMatches
        }
        return siteKeysEquivalent(clean, site.key)
    }

    private static func resolveSiteOverride(
        for site: CmsSite,
        in overrides: [String: SiteOverride],
        precomputedOrderedIds: [String]? = nil,
        precomputedIdSet: Set<String>? = nil
    ) -> SiteOverride? {
        guard !overrides.isEmpty else { return nil }
        let orderedIds = precomputedOrderedIds ?? sitePickerIdentities(for: site)
        for id in orderedIds {
            if let ov = overrides[id] { return ov }
        }
        let idSet = precomputedIdSet ?? Set(orderedIds)
        for (storedKey, ov) in overrides {
            if matchesPickerIdentityKey(storedKey, site: site, precomputed: idSet) {
                return ov
            }
        }
        return nil
    }

    /// Applies persisted public & private `pickerSiteOverrides`, `pickerRemovedSites`,
    /// and `pickerSiteOrder` onto `config` cleanly and idempotently without cross-space bleed.
    public func applySiteOverrides(to config: CmsConfig) -> CmsConfig {
        lock.lock()
        let pubOverridesSnap = siteOverridesCache
        let pubRemovedSnap = pickerRemovedSitesCache
        let pubOrderSnap = pickerSiteOrderCache
        let privOverridesSnap = privateSiteOverridesCache
        let privRemovedSnap = privatePickerRemovedSitesCache
        let privOrderSnap = privatePickerSiteOrderCache
        lock.unlock()
        return Self.applyDualSpaceSiteOverrides(
            to: config,
            publicOverrides: pubOverridesSnap,
            publicRemoved: pubRemovedSnap,
            publicOrder: pubOrderSnap,
            privateOverrides: privOverridesSnap,
            privateRemoved: privRemovedSnap,
            privateOrder: privOrderSnap
        )
    }

    private static func applyDualSpaceSiteOverrides(
        to config: CmsConfig,
        publicOverrides: [String: SiteOverride],
        publicRemoved: [String],
        publicOrder: [String],
        privateOverrides: [String: SiteOverride],
        privateRemoved: [String],
        privateOrder: [String]
    ) -> CmsConfig {
        let hasAnyPublic = !publicOverrides.isEmpty || !publicRemoved.isEmpty || !publicOrder.isEmpty
        let hasAnyPrivate = !privateOverrides.isEmpty || !privateRemoved.isEmpty || !privateOrder.isEmpty
        guard hasAnyPublic || hasAnyPrivate else {
            return config
        }

        var nextSites: [CmsSite] = []
        nextSites.reserveCapacity(config.sites.count)
        var updatedOwners = config.siteOwners
        var ownerIdxByKey: [String: Int] = [:]
        ownerIdxByKey.reserveCapacity(updatedOwners.count)
        for (idx, owner) in updatedOwners.enumerated() where ownerIdxByKey[owner.canonicalKey] == nil {
            ownerIdxByKey[owner.canonicalKey] = idx
        }
        var extraPrivateKeys = config.knownPrivateSiteKeys
        let needsOrder = !publicOrder.isEmpty || !privateOrder.isEmpty
        var orderedIdSetsBySiteIndex: [Set<String>] = []
        if needsOrder {
            orderedIdSetsBySiteIndex.reserveCapacity(config.sites.count)
        }

        for site in config.sites {
            let initiallyPrivate = site.isEffectivelyPrivate
            let primaryRemoved = initiallyPrivate ? privateRemoved : publicRemoved
            let primaryOverrides = initiallyPrivate ? privateOverrides : publicOverrides
            let needsIdentity = !primaryRemoved.isEmpty
                || !primaryOverrides.isEmpty
                || (!initiallyPrivate && (!privateRemoved.isEmpty || !privateOverrides.isEmpty))
                || needsOrder
            let orderedIds = needsIdentity ? sitePickerIdentities(for: site) : []
            let idSet = orderedIds.isEmpty ? Set<String>() : Set(orderedIds)

            if !primaryRemoved.isEmpty {
                let isRemoved = primaryRemoved.contains { matchesPickerIdentityKey($0, site: site, precomputed: idSet) }
                if isRemoved { continue }
            }

            let primaryOverride = primaryOverrides.isEmpty
                ? nil
                : resolveSiteOverride(for: site, in: primaryOverrides, precomputedOrderedIds: orderedIds, precomputedIdSet: idSet)
            if primaryOverride?.hidden == true { continue }

            var effective = primaryOverride?.applyTo(site) ?? site
            var appliedAnyOverride = primaryOverride != nil

            // If a public override transitioned this site into private space, also honor private-space removals/overrides.
            if !initiallyPrivate && effective.isEffectivelyPrivate {
                let effOrderedIds = appliedAnyOverride ? sitePickerIdentities(for: effective) : orderedIds
                let effIdSet = appliedAnyOverride ? Set(effOrderedIds) : idSet
                if !privateRemoved.isEmpty {
                    let isPrivRemoved = privateRemoved.contains {
                        matchesPickerIdentityKey($0, site: effective, precomputed: effIdSet)
                    }
                    if isPrivRemoved { continue }
                }
                if !privateOverrides.isEmpty,
                   let privOverride = resolveSiteOverride(
                       for: effective,
                       in: privateOverrides,
                       precomputedOrderedIds: effOrderedIds,
                       precomputedIdSet: effIdSet
                   )
                {
                    if privOverride.hidden == true { continue }
                    effective = privOverride.applyTo(effective)
                    effective.isPrivate = true
                    appliedAnyOverride = true
                }
            }

            if effective.isEffectivelyPrivate {
                extraPrivateKeys.insert(effective.key)
                if !effective.subscriptionId.isEmpty {
                    extraPrivateKeys.insert("\(effective.rawKey)_\(effective.subscriptionId)")
                }
            }
            if let idx = ownerIdxByKey[effective.key] {
                updatedOwners[idx].siteName = effective.name
                updatedOwners[idx].isPrivate = effective.isEffectivelyPrivate
                updatedOwners[idx].isSupported = effective.supported
                updatedOwners[idx].unsupportedReason = effective.unsupportedReason
            }
            nextSites.append(effective)
            if needsOrder {
                if appliedAnyOverride {
                    orderedIdSetsBySiteIndex.append(Set(sitePickerIdentities(for: effective)))
                } else {
                    orderedIdSetsBySiteIndex.append(idSet)
                }
            }
        }

        if needsOrder && nextSites.count > 1 {
            let indexed = nextSites.enumerated().map { originalIdx, site -> (rank: Int, originalIdx: Int, site: CmsSite) in
                let ids = orderedIdSetsBySiteIndex[originalIdx]
                let orderList = site.isEffectivelyPrivate ? privateOrder : publicOrder
                let rank = orderList.isEmpty
                    ? Int.max
                    : (orderList.firstIndex { matchesPickerIdentityKey($0, site: site, precomputed: ids) } ?? Int.max)
                return (rank, originalIdx, site)
            }
            nextSites = indexed.sorted { lhs, rhs in
                if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
                return lhs.originalIdx < rhs.originalIdx
            }.map(\.site)
        }

        return CmsConfig(
            sites: nextSites,
            lives: config.lives,
            depots: config.depots,
            parses: config.parses,
            rules: config.rules,
            ads: config.ads,
            spider: config.spider,
            siteOwners: updatedOwners,
            privateSubscriptionIds: config.privateSubscriptionIds,
            publicSubscriptionIds: config.publicSubscriptionIds,
            unhydratedPublicSubscriptionIds: config.unhydratedPublicSubscriptionIds,
            knownPrivateSiteKeys: extraPrivateKeys,
            ambiguousLegacyRawKeys: config.ambiguousLegacyRawKeys
        )
    }

    /// Conservative fail-closed privacy-leak guard for watch history shown in public UI.
    /// Rejects any entry belonging to a private site/subscription OR any orphaned legacy entry
    /// whose site cannot be confirmed against a currently loaded public site or known non-private
    /// external media library scheme.
    public func isHistoryConfirmedPublic(_ item: WatchHistoryItem, config: CmsConfig) -> Bool {
        lock.lock()
        let knownPrivSubs = knownPrivateSubscriptionIdsCache
        let knownPrivSites = knownPrivateSiteKeysCache
        lock.unlock()
        return isHistoryConfirmedPublic(
            item,
            config: config,
            knownPrivSubs: knownPrivSubs,
            knownPrivSites: knownPrivSites
        )
    }

    private func isHistoryConfirmedPublic(
        _ item: WatchHistoryItem,
        config: CmsConfig,
        knownPrivSubs: Set<String>,
        knownPrivSites: Set<String>
    ) -> Bool {
        let cleanSite = item.site.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSite.isEmpty else { return false }

        if config.isPrivateSiteKey(cleanSite) {
            return false
        }
        let subId = item.subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subId.isEmpty && (config.privateSubscriptionIds.contains(subId) || knownPrivSubs.contains(subId)) {
            return false
        }
        if knownPrivSites.contains(cleanSite) {
            return false
        }

        if config.isPublicDisplayAllowed(cleanSite) {
            return true
        }

        if config.privateSiteKeySet.contains(cleanSite) {
            return false
        }
        var baseScopedKey: String?
        if let parsed = CmsSite.parseScopedKey(cleanSite) {
            let stripped = Self.stripIntraSubDisambiguator(parsed.rawKey)
            if stripped != parsed.rawKey && !stripped.isEmpty {
                let candidate = CmsSite.canonicalScopedKey(rawKey: stripped, subscriptionId: parsed.subscriptionId)
                if config.privateSiteKeySet.contains(candidate) {
                    return false
                }
                baseScopedKey = candidate
            }
        }
        if config.publicSiteKeySet.contains(cleanSite) {
            return true
        }
        if let candidate = baseScopedKey, config.publicSiteKeySet.contains(candidate) {
            return true
        }

        let lower = cleanSite.lowercased()
        for prefix in Self.knownMediaLibraryPrefixes where lower.hasPrefix(prefix) {
            return true
        }

        if Self.isSimVerifyLaunchMode,
           (lower.hasPrefix("demo_") || lower.hasPrefix("sim_"))
        {
            return true
        }

        return false
    }

    public func visiblePublicWatchHistory(for config: CmsConfig) -> [WatchHistoryItem] {
        lock.lock()
        let items = historyCache
        let knownPrivSubs = knownPrivateSubscriptionIdsCache
        let knownPrivSites = knownPrivateSiteKeysCache
        lock.unlock()
        return items.filter {
            isHistoryConfirmedPublic(
                $0,
                config: config,
                knownPrivSubs: knownPrivSubs,
                knownPrivSites: knownPrivSites
            )
        }
    }

    // MARK: - Sandbox Container UUID Path Remapping

    private static let sandboxContainerDocumentsRegex = try? NSRegularExpression(
        pattern: #"/Containers/Data/Application/[0-9A-Fa-f-]+/Documents/(.+)$"#,
        options: []
    )

    /// Rewrites iOS sandbox container UUID paths (e.g.
    /// `/var/mobile/Containers/Data/Application/<OLD-UUID>/Documents/Marco Movie/foo.mp4`)
    /// to `<currentDocumentsDir>/Marco Movie/foo.mp4` (also supporting `MarcoDownloads/`
    /// and `MarcoLocalMedia/`).
    public static func remapSandboxFilePath(_ rawPath: String, currentDocumentsDir: URL) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let normalized: String
        if trimmed.lowercased().hasPrefix("file://"), let parsed = URL(string: trimmed) {
            normalized = parsed.path
        } else {
            normalized = trimmed
        }

        let currentDocsPath = currentDocumentsDir.standardizedFileURL.path
        if normalized.hasPrefix(currentDocsPath + "/") || normalized == currentDocsPath {
            return normalized
        }

        var relativeSubpath: String?
        if let range = normalized.range(of: "/Documents/Marco Movie/") {
            relativeSubpath = "Marco Movie/" + String(normalized[range.upperBound...])
        } else if let range = normalized.range(of: "/Documents/MarcoDownloads/") {
            relativeSubpath = "MarcoDownloads/" + String(normalized[range.upperBound...])
        } else if let range = normalized.range(of: "/Documents/MarcoLocalMedia/") {
            relativeSubpath = "MarcoLocalMedia/" + String(normalized[range.upperBound...])
        } else if let re = sandboxContainerDocumentsRegex,
                  let match = re.firstMatch(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)),
                  let capRange = Range(match.range(at: 1), in: normalized)
        {
            relativeSubpath = String(normalized[capRange])
        } else if !normalized.hasPrefix("/") {
            for relPrefix in ["Marco Movie/", "MarcoDownloads/", "MarcoLocalMedia/"] where normalized.hasPrefix(relPrefix) {
                relativeSubpath = normalized
                break
            }
        }

        guard let rel = relativeSubpath, !rel.isEmpty else {
            return trimmed
        }

        let remapped = currentDocumentsDir.appendingPathComponent(rel).path
        let fm = FileManager.default
        if fm.fileExists(atPath: remapped) {
            return remapped
        }
        if rel.hasPrefix("MarcoDownloads/") {
            let tail = String(rel.dropFirst("MarcoDownloads/".count))
            let legacyAlt = currentDocumentsDir.appendingPathComponent("Marco Movie").appendingPathComponent(tail).path
            if fm.fileExists(atPath: legacyAlt) {
                return legacyAlt
            }
        } else if rel.hasPrefix("Marco Movie/") {
            let tail = String(rel.dropFirst("Marco Movie/".count))
            let nativeAlt = currentDocumentsDir.appendingPathComponent("MarcoDownloads").appendingPathComponent(tail).path
            if fm.fileExists(atPath: nativeAlt) {
                return nativeAlt
            }
        }
        // If original path is not an outdated Containers/Data/Application UUID path and already exists on disk, preserve it.
        if !normalized.contains("/Containers/Data/Application/"), fm.fileExists(atPath: normalized) {
            return normalized
        }
        return remapped
    }

    public func remapDownloadPath(_ rawPath: String) -> String {
        Self.remapSandboxFilePath(rawPath, currentDocumentsDir: documentsDirectory)
    }

    // MARK: - Watch History & Favorites

    public func publicWatchHistory() -> [WatchHistoryItem] {
        lock.lock()
        defer { lock.unlock() }
        return historyCache
    }

    public func privateWatchHistory() -> [WatchHistoryItem] {
        lock.lock()
        defer { lock.unlock() }
        let legacyPriv = historyCache.filter { isPrivateHistoryEntryLocked($0) }
        if legacyPriv.isEmpty {
            return privateHistoryCache
        }
        var byKey: [String: WatchHistoryItem] = [:]
        for item in legacyPriv {
            byKey[item.key] = item
        }
        for item in privateHistoryCache {
            if let existing = byKey[item.key] {
                if item.updated >= existing.updated {
                    byKey[item.key] = item
                }
            } else {
                byKey[item.key] = item
            }
        }
        return Array(
            byKey.values.sorted { a, b in
                if a.updated != b.updated { return a.updated > b.updated }
                return a.key < b.key
            }.prefix(CmsParser.maxHistoryEntries)
        )
    }

    public func watchHistory() -> [WatchHistoryItem] {
        isPrivateSpaceActive ? privateWatchHistory() : publicWatchHistory()
    }

    public func saveWatchHistoryRaw(_ items: [WatchHistoryItem]) {
        lock.lock()
        defer { lock.unlock() }
        historyCache = Array(items.prefix(CmsParser.maxHistoryEntries))
        mutationVersionCounter &+= 1
        writeCodableAtomically(historyCache, to: file("history.json"))
    }

    public func savePrivateWatchHistoryRaw(_ items: [WatchHistoryItem]) {
        lock.lock()
        defer { lock.unlock() }
        privateHistoryCache = Array(items.prefix(CmsParser.maxHistoryEntries))
        writeCodableAtomically(privateHistoryCache, to: file("private_history.json"))
    }

    public func upsertWatchHistory(_ item: WatchHistoryItem) {
        let isPrivActive = isPrivateSpaceActive
        lock.lock()
        defer { lock.unlock() }

        if isPrivActive {
            var normalized = item
            if let prevExisting = privateHistoryCache.first(where: { $0.key == item.key }),
               normalized.updated <= prevExisting.updated
            {
                normalized.updated = prevExisting.updated + 1
            }
            if let parsed = CmsSite.parseScopedKey(normalized.site) {
                let legacySuffixed = "\(parsed.rawKey)_\(parsed.subscriptionId)"
                let legacyMatches = privateHistoryCache.filter { existing in
                    guard existing.id == normalized.id, existing.site != normalized.site else { return false }
                    return existing.site == legacySuffixed
                }
                if !legacyMatches.isEmpty {
                    for old in legacyMatches where normalized.updated <= old.updated {
                        normalized.updated = old.updated + 1
                    }
                    let legacyKeys = Set(legacyMatches.map(\.key))
                    privateHistoryCache.removeAll { legacyKeys.contains($0.key) }
                }
            }
            privateHistoryCache = CmsParser.upsertHistory(privateHistoryCache, entry: normalized)
            writeCodableAtomically(privateHistoryCache, to: file("private_history.json"))
            return
        }

        var normalized = item
        if let prevDel = tombstonesCache["hist:\(item.key)"], normalized.updated <= prevDel {
            normalized.updated = prevDel + 1
        }
        if let prevExisting = historyCache.first(where: { $0.key == item.key }),
           normalized.updated <= prevExisting.updated
        {
            normalized.updated = prevExisting.updated + 1
        }

        if let parsed = CmsSite.parseScopedKey(normalized.site) {
            let legacySuffixed = "\(parsed.rawKey)_\(parsed.subscriptionId)"
            let bareAllowed = isUnambiguousLegacyRawKeyLocked(parsed.rawKey, forSubscriptionId: parsed.subscriptionId)
            let legacyMatches = historyCache.filter { existing in
                guard existing.id == normalized.id, existing.site != normalized.site else { return false }
                if existing.site == legacySuffixed { return true }
                if bareAllowed && existing.site == parsed.rawKey { return true }
                return false
            }
            if !legacyMatches.isEmpty {
                for old in legacyMatches {
                    if normalized.updated <= old.updated {
                        normalized.updated = old.updated + 1
                    }
                    tombstonesCache["hist:\(old.key)"] = max(normalized.updated, old.updated + 1)
                }
                let legacyKeys = Set(legacyMatches.map(\.key))
                historyCache.removeAll { legacyKeys.contains($0.key) }
                boundTombstonesLocked()
            }
        }

        historyCache = CmsParser.upsertHistory(historyCache, entry: normalized)
        tombstonesCache.removeValue(forKey: "hist:\(normalized.key)")
        mutationVersionCounter &+= 1
        writeCodableAtomically(historyCache, to: file("history.json"))
        writeCodableAtomically(tombstonesCache, to: file("tombstones.json"))
    }

    public func removeWatchHistory(site: String, id: String, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        let isPrivActive = isPrivateSpaceActive
        lock.lock()
        defer { lock.unlock() }
        let targetKey = "\(site)\n\(id)"

        if isPrivActive {
            privateHistoryCache.removeAll {
                $0.key == targetKey || ($0.id == id && siteKeysEquivalentLocked($0.site, site))
            }
            writeCodableAtomically(privateHistoryCache, to: file("private_history.json"))
            let hadLegacyPrivMatch = historyCache.contains {
                isPrivateHistoryEntryLocked($0)
                    && ($0.key == targetKey || ($0.id == id && siteKeysEquivalentLocked($0.site, site)))
            }
            if hadLegacyPrivMatch {
                historyCache.removeAll {
                    isPrivateHistoryEntryLocked($0)
                        && ($0.key == targetKey || ($0.id == id && siteKeysEquivalentLocked($0.site, site)))
                }
                writeCodableAtomically(historyCache, to: file("history.json"))
            }
            return
        }

        let existingTs = historyCache.first(where: { $0.key == targetKey })?.updated ?? 0
        historyCache.removeAll { $0.key == targetKey }
        recordTombstoneLocked(key: "hist:\(targetKey)", timestampMs: max(nowMs, existingTs + 1))
        mutationVersionCounter &+= 1
        writeCodableAtomically(historyCache, to: file("history.json"))
    }

    public func clearWatchHistory(nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        let isPrivActive = isPrivateSpaceActive
        lock.lock()
        defer { lock.unlock() }

        if isPrivActive {
            privateHistoryCache = []
            writeCodableAtomically(privateHistoryCache, to: file("private_history.json"))
            let hadLegacyPriv = historyCache.contains { isPrivateHistoryEntryLocked($0) }
            if hadLegacyPriv {
                historyCache.removeAll { isPrivateHistoryEntryLocked($0) }
                writeCodableAtomically(historyCache, to: file("history.json"))
            }
            return
        }

        for item in historyCache {
            tombstonesCache["hist:\(item.key)"] = max(nowMs, item.updated + 1)
        }
        boundTombstonesLocked()
        historyCache = []
        mutationVersionCounter &+= 1
        writeCodableAtomically(historyCache, to: file("history.json"))
        writeCodableAtomically(tombstonesCache, to: file("tombstones.json"))
    }

    public func favorites() -> [FavoriteItem] {
        lock.lock()
        defer { lock.unlock() }
        return favoritesCache
    }

    public func saveFavoritesRaw(_ items: [FavoriteItem]) {
        lock.lock()
        defer { lock.unlock() }
        favoritesCache = Array(items.prefix(CmsParser.maxFavoriteEntries))
        mutationVersionCounter &+= 1
        writeCodableAtomically(favoritesCache, to: file("favorites.json"))
    }

    public func privateFavorites() -> [FavoriteItem] {
        lock.lock()
        defer { lock.unlock() }
        return privateFavoritesCache
    }

    public func savePrivateFavorites(_ items: [FavoriteItem]) {
        lock.lock()
        defer { lock.unlock() }
        privateFavoritesCache = Array(items.prefix(CmsParser.maxFavoriteEntries))
        writeCodableAtomically(privateFavoritesCache, to: file("private_favorites.json"))
    }

    public func isFavorite(site: String, id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let cleanSite = site.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSite.isEmpty, !cleanId.isEmpty else { return false }
        if favoritesCache.contains(where: { $0.id == cleanId && siteKeysEquivalentLocked($0.site, cleanSite) }) {
            return true
        }
        if privateFavoritesCache.contains(where: { $0.id == cleanId && siteKeysEquivalentLocked($0.site, cleanSite) }) {
            return true
        }
        return false
    }

    public func isFavorite(site: String, id: String, isPrivateSpace: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let cleanSite = site.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSite.isEmpty, !cleanId.isEmpty else { return false }
        let target = isPrivateSpace ? privateFavoritesCache : favoritesCache
        return target.contains(where: { $0.id == cleanId && siteKeysEquivalentLocked($0.site, cleanSite) })
    }

    @discardableResult
    public func toggleFavorite(
        site: String,
        video: CmsVideo,
        isPrivateSpace: Bool = false,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let targetKey = "\(site)\n\(video.id)"

        if isPrivateSpace {
            if let idx = privateFavoritesCache.firstIndex(where: {
                $0.key == targetKey || ($0.id == video.id && siteKeysEquivalentLocked($0.site, site))
            }) {
                privateFavoritesCache.remove(at: idx)
                writeCodableAtomically(privateFavoritesCache, to: file("private_favorites.json"))
                return false
            }
            let fav = FavoriteItem(
                site: site,
                id: video.id,
                title: video.title,
                poster: video.poster,
                remarks: video.remarks,
                updated: nowMs
            )
            privateFavoritesCache.insert(fav, at: 0)
            if privateFavoritesCache.count > CmsParser.maxFavoriteEntries {
                privateFavoritesCache = Array(privateFavoritesCache.prefix(CmsParser.maxFavoriteEntries))
            }
            writeCodableAtomically(privateFavoritesCache, to: file("private_favorites.json"))
            return true
        }

        let nowFav: Bool
        if let idx = favoritesCache.firstIndex(where: { $0.key == targetKey }) {
            let removedTs = favoritesCache[idx].updated
            let prevAddTs = tombstonesCache["add:\(targetKey)"] ?? 0
            let effectiveDelTs = max(nowMs, max(removedTs, prevAddTs) + 1)
            favoritesCache.remove(at: idx)
            tombstonesCache["fav:\(targetKey)"] = effectiveDelTs
            tombstonesCache.removeValue(forKey: "add:\(targetKey)")
            nowFav = false
        } else if let legacyIdx = favoritesCache.firstIndex(where: { existing in
            guard existing.id == video.id, existing.site != site else { return false }
            return siteKeysEquivalentLocked(existing.site, site)
        }) {
            let removed = favoritesCache.remove(at: legacyIdx)
            let prevAddTs = tombstonesCache["add:\(removed.key)"] ?? 0
            let effectiveDelTs = max(nowMs, max(removed.updated, prevAddTs) + 1)
            tombstonesCache["fav:\(removed.key)"] = effectiveDelTs
            tombstonesCache.removeValue(forKey: "add:\(removed.key)")
            nowFav = false
        } else {
            let prevDelTs = tombstonesCache["fav:\(targetKey)"] ?? 0
            let effectiveAddTs = max(nowMs, prevDelTs + 1)
            let fav = FavoriteItem(
                site: site,
                id: video.id,
                title: video.title,
                poster: video.poster,
                remarks: video.remarks,
                updated: effectiveAddTs
            )
            favoritesCache.insert(fav, at: 0)
            if favoritesCache.count > CmsParser.maxFavoriteEntries {
                favoritesCache = Array(favoritesCache.prefix(CmsParser.maxFavoriteEntries))
            }
            tombstonesCache["add:\(targetKey)"] = effectiveAddTs
            tombstonesCache.removeValue(forKey: "fav:\(targetKey)")
            nowFav = true
        }
        mutationVersionCounter &+= 1
        boundTombstonesLocked()
        writeCodableAtomically(favoritesCache, to: file("favorites.json"))
        writeCodableAtomically(tombstonesCache, to: file("tombstones.json"))
        return nowFav
    }

    public func removeFavorite(
        site: String,
        id: String,
        isPrivate: Bool? = nil,
        nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        lock.lock()
        defer { lock.unlock() }
        let cleanSite = site.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSite.isEmpty, !cleanId.isEmpty else { return }

        var removedFromPrivate = false
        if isPrivate != false {
            let hadPrivateMatch = privateFavoritesCache.contains {
                $0.id == cleanId && siteKeysEquivalentLocked($0.site, cleanSite)
            }
            if hadPrivateMatch {
                privateFavoritesCache.removeAll {
                    $0.id == cleanId && siteKeysEquivalentLocked($0.site, cleanSite)
                }
                writeCodableAtomically(privateFavoritesCache, to: file("private_favorites.json"))
                removedFromPrivate = true
                if isPrivate == true {
                    return
                }
            } else if isPrivate == true {
                return
            }
        }

        let targetKey = "\(cleanSite)\n\(cleanId)"
        let matchingPublic = favoritesCache.filter {
            $0.id == cleanId && siteKeysEquivalentLocked($0.site, cleanSite)
        }
        if !matchingPublic.isEmpty {
            for item in matchingPublic {
                let prevAddTs = tombstonesCache["add:\(item.key)"] ?? 0
                let effectiveDelTs = max(nowMs, max(item.updated, prevAddTs) + 1)
                tombstonesCache["fav:\(item.key)"] = effectiveDelTs
                tombstonesCache.removeValue(forKey: "add:\(item.key)")
            }
            favoritesCache.removeAll {
                $0.id == cleanId && siteKeysEquivalentLocked($0.site, cleanSite)
            }
        } else if removedFromPrivate || isKnownPrivateSiteKeyLocked(cleanSite) {
            return
        } else {
            let prevAddTs = tombstonesCache["add:\(targetKey)"] ?? 0
            tombstonesCache["fav:\(targetKey)"] = max(nowMs, prevAddTs + 1)
            tombstonesCache.removeValue(forKey: "add:\(targetKey)")
        }
        mutationVersionCounter &+= 1
        boundTombstonesLocked()
        writeCodableAtomically(favoritesCache, to: file("favorites.json"))
        writeCodableAtomically(tombstonesCache, to: file("tombstones.json"))
    }

    public func clearFavorites(nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        lock.lock()
        defer { lock.unlock() }
        for fav in favoritesCache {
            let prevAdd = tombstonesCache["add:\(fav.key)"] ?? 0
            tombstonesCache["fav:\(fav.key)"] = max(nowMs, max(fav.updated, prevAdd) + 1)
            tombstonesCache.removeValue(forKey: "add:\(fav.key)")
        }
        boundTombstonesLocked()
        favoritesCache = []
        mutationVersionCounter &+= 1
        writeCodableAtomically(favoritesCache, to: file("favorites.json"))
        writeCodableAtomically(tombstonesCache, to: file("tombstones.json"))
    }

    // MARK: - Search History, Skip Records, Overrides, Standalone Lives

    public func searchHistory(isPrivateSpace: Bool = false) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return isPrivateSpace ? privateSearchHistoryCache : searchHistoryCache
    }

    public func saveSearchHistory(_ items: [String], isPrivateSpace: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        let bounded = Array(items.prefix(24))
        if isPrivateSpace {
            privateSearchHistoryCache = bounded
            writeCodableAtomically(privateSearchHistoryCache, to: file("private_search_history.json"))
        } else {
            searchHistoryCache = bounded
            writeCodableAtomically(searchHistoryCache, to: file("search_history.json"))
        }
    }

    public func addSearchKeyword(_ keyword: String, isPrivateSpace: Bool = false) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        if isPrivateSpace {
            privateSearchHistoryCache.removeAll { $0 == trimmed }
            privateSearchHistoryCache.insert(trimmed, at: 0)
            if privateSearchHistoryCache.count > 24 {
                privateSearchHistoryCache = Array(privateSearchHistoryCache.prefix(24))
            }
            writeCodableAtomically(privateSearchHistoryCache, to: file("private_search_history.json"))
        } else {
            searchHistoryCache.removeAll { $0 == trimmed }
            searchHistoryCache.insert(trimmed, at: 0)
            if searchHistoryCache.count > 24 {
                searchHistoryCache = Array(searchHistoryCache.prefix(24))
            }
            writeCodableAtomically(searchHistoryCache, to: file("search_history.json"))
        }
    }

    public func removeSearchKeyword(_ keyword: String, isPrivateSpace: Bool = false) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        if isPrivateSpace {
            privateSearchHistoryCache.removeAll { $0 == trimmed }
            writeCodableAtomically(privateSearchHistoryCache, to: file("private_search_history.json"))
        } else {
            searchHistoryCache.removeAll { $0 == trimmed }
            writeCodableAtomically(searchHistoryCache, to: file("search_history.json"))
        }
    }

    public func clearSearchHistory(isPrivateSpace: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        if isPrivateSpace {
            privateSearchHistoryCache = []
            writeCodableAtomically(privateSearchHistoryCache, to: file("private_search_history.json"))
        } else {
            searchHistoryCache = []
            writeCodableAtomically(searchHistoryCache, to: file("search_history.json"))
        }
    }

    public func videoSkipRecord(for key: String) -> VideoSkipRecord? {
        lock.lock()
        defer { lock.unlock() }
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { return nil }
        let parts = cleanKey.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2 {
            let siteKey = String(parts[0])
            let videoId = String(parts[1])
            if isKnownPrivateSiteKeyLocked(siteKey) {
                return lookupVideoSkipLocked(in: privateVideoSkipRecordsCache, siteKey: siteKey, videoId: videoId, exactKey: cleanKey)
            }
            return lookupVideoSkipLocked(in: videoSkipRecordsCache, siteKey: siteKey, videoId: videoId, exactKey: cleanKey)
        }
        return videoSkipRecordsCache[cleanKey] ?? privateVideoSkipRecordsCache[cleanKey]
    }

    public func videoSkipRecord(
        site: String,
        videoId: String,
        subscriptionId: String = "",
        rawSiteKey: String = "",
        isPrivate: Bool = false
    ) -> VideoSkipRecord? {
        lock.lock()
        defer { lock.unlock() }
        let cleanSite = site.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVideoId = videoId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSite.isEmpty, !cleanVideoId.isEmpty else { return nil }
        let cleanSub = subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRaw = rawSiteKey.trimmingCharacters(in: .whitespacesAndNewlines)

        let candidateSites = buildVideoSkipCandidateSites(site: cleanSite, subscriptionId: cleanSub, rawSiteKey: cleanRaw)
        let effectivePrivate = isPrivate
            || (!cleanSub.isEmpty && knownPrivateSubscriptionIdsCache.contains(cleanSub))
            || candidateSites.contains(where: { isKnownPrivateSiteKeyLocked($0) })
        let store = effectivePrivate ? privateVideoSkipRecordsCache : videoSkipRecordsCache

        for cand in candidateSites {
            if let hit = store["\(cand)\n\(cleanVideoId)"] {
                return hit
            }
        }
        return lookupVideoSkipLocked(in: store, siteKey: cleanSite, videoId: cleanVideoId, exactKey: "\(cleanSite)\n\(cleanVideoId)")
    }

    public func allVideoSkipRecords() -> [String: VideoSkipRecord] {
        lock.lock()
        defer { lock.unlock() }
        return videoSkipRecordsCache
    }

    public func setVideoSkipRecord(_ record: VideoSkipRecord?, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { return }
        let parts = cleanKey.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 2 && isKnownPrivateSiteKeyLocked(String(parts[0])) {
            if let rec = record {
                privateVideoSkipRecordsCache[cleanKey] = rec
            } else {
                privateVideoSkipRecordsCache.removeValue(forKey: cleanKey)
            }
            return
        }
        if let rec = record {
            videoSkipRecordsCache[cleanKey] = rec
            if videoSkipRecordsCache.count > Self.maxVideoSkipRecords {
                let kept = videoSkipRecordsCache.sorted { $0.value.updated > $1.value.updated }.prefix(Self.maxVideoSkipRecords)
                videoSkipRecordsCache = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
        } else {
            videoSkipRecordsCache.removeValue(forKey: cleanKey)
        }
        writeCodableAtomically(videoSkipRecordsCache, to: file("video_skip_records.json"))
    }

    public func setVideoSkipRecord(
        _ record: VideoSkipRecord?,
        site: String,
        videoId: String,
        subscriptionId: String = "",
        rawSiteKey: String = "",
        isPrivate: Bool = false
    ) {
        lock.lock()
        defer { lock.unlock() }
        let cleanSite = site.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVideoId = videoId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSite.isEmpty, !cleanVideoId.isEmpty else { return }
        let cleanSub = subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRaw = rawSiteKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateSites = buildVideoSkipCandidateSites(site: cleanSite, subscriptionId: cleanSub, rawSiteKey: cleanRaw)
        let effectivePrivate = isPrivate
            || (!cleanSub.isEmpty && knownPrivateSubscriptionIdsCache.contains(cleanSub))
            || candidateSites.contains(where: { isKnownPrivateSiteKeyLocked($0) })
        let primaryKey = "\(cleanSite)\n\(cleanVideoId)"

        if effectivePrivate {
            // Strictly RAM-only for private space; never written to disk.
            for cand in candidateSites {
                privateVideoSkipRecordsCache.removeValue(forKey: "\(cand)\n\(cleanVideoId)")
            }
            if let rec = record, rec.intro > 0 || rec.outro > 0 {
                privateVideoSkipRecordsCache[primaryKey] = rec
            }
            return
        }

        for existingKey in Array(videoSkipRecordsCache.keys) {
            let parts = existingKey.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, String(parts[1]) == cleanVideoId else { continue }
            let existingSite = String(parts[0])
            if candidateSites.contains(existingSite) || siteKeysEquivalentLocked(existingSite, cleanSite) {
                videoSkipRecordsCache.removeValue(forKey: existingKey)
            }
        }
        if let rec = record, rec.intro > 0 || rec.outro > 0 {
            videoSkipRecordsCache[primaryKey] = rec
            if videoSkipRecordsCache.count > Self.maxVideoSkipRecords {
                let kept = videoSkipRecordsCache.sorted { $0.value.updated > $1.value.updated }.prefix(Self.maxVideoSkipRecords)
                videoSkipRecordsCache = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
        }
        writeCodableAtomically(videoSkipRecordsCache, to: file("video_skip_records.json"))
    }

    public func clearPrivateVideoSkipRecords() {
        lock.lock()
        defer { lock.unlock() }
        privateVideoSkipRecordsCache = [:]
    }

    public func standaloneLiveSources() -> [StandaloneLiveSource] {
        lock.lock()
        defer { lock.unlock() }
        return standaloneLivesCache
    }

    public func standaloneLiveSources(isPrivate: Bool) -> [StandaloneLiveSource] {
        lock.lock()
        defer { lock.unlock() }
        return standaloneLivesCache.filter { $0.isPrivate == isPrivate }
    }

    public func saveStandaloneLiveSources(_ sources: [StandaloneLiveSource]) {
        lock.lock()
        defer { lock.unlock() }
        standaloneLivesCache = sources
        bumpConfigVersionLocked()
        writeCodableAtomically(standaloneLivesCache, to: file("standalone_lives.json"))
    }

    public func upsertStandaloneLiveSource(_ source: StandaloneLiveSource) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = standaloneLivesCache.firstIndex(where: { $0.id == source.id }) {
            standaloneLivesCache[idx] = source
        } else {
            standaloneLivesCache.append(source)
        }
        bumpConfigVersionLocked()
        writeCodableAtomically(standaloneLivesCache, to: file("standalone_lives.json"))
    }

    public func deleteStandaloneLiveSource(id: String) {
        lock.lock()
        defer { lock.unlock() }
        standaloneLivesCache.removeAll { $0.id == id }
        bumpConfigVersionLocked()
        writeCodableAtomically(standaloneLivesCache, to: file("standalone_lives.json"))
    }

    public func publicSiteOverrides() -> [String: SiteOverride] {
        lock.lock()
        defer { lock.unlock() }
        return siteOverridesCache
    }

    public func savePublicSiteOverrides(_ overrides: [String: SiteOverride]) {
        lock.lock()
        defer { lock.unlock() }
        siteOverridesCache = overrides.filter { !$0.value.isEmpty }
        bumpConfigVersionLocked()
        writeCodableAtomically(siteOverridesCache, to: file("site_overrides.json"))
    }

    public func privateSiteOverrides() -> [String: SiteOverride] {
        lock.lock()
        defer { lock.unlock() }
        return privateSiteOverridesCache
    }

    public func savePrivateSiteOverrides(_ overrides: [String: SiteOverride]) {
        lock.lock()
        defer { lock.unlock() }
        privateSiteOverridesCache = overrides.filter { !$0.value.isEmpty }
        bumpConfigVersionLocked()
        writeCodableAtomically(privateSiteOverridesCache, to: file("private_site_overrides.json"))
    }

    public func siteOverrides() -> [String: SiteOverride] {
        isPrivateSpaceActive ? privateSiteOverrides() : publicSiteOverrides()
    }

    public func saveSiteOverrides(_ overrides: [String: SiteOverride]) {
        if isPrivateSpaceActive {
            savePrivateSiteOverrides(overrides)
        } else {
            savePublicSiteOverrides(overrides)
        }
    }

    public func pickerSiteOverrides() -> [String: SiteOverride] {
        siteOverrides()
    }

    public func savePickerSiteOverrides(_ overrides: [String: SiteOverride]) {
        saveSiteOverrides(overrides)
    }

    public func publicPickerSiteOrder() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return pickerSiteOrderCache
    }

    public func savePublicPickerSiteOrder(_ order: [String]) {
        lock.lock()
        defer { lock.unlock() }
        pickerSiteOrderCache = order
        bumpConfigVersionLocked()
        writeCodableAtomically(pickerSiteOrderCache, to: file("picker_site_order.json"))
    }

    public func privatePickerSiteOrder() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return privatePickerSiteOrderCache
    }

    public func savePrivatePickerSiteOrder(_ order: [String]) {
        lock.lock()
        defer { lock.unlock() }
        privatePickerSiteOrderCache = order
        bumpConfigVersionLocked()
        writeCodableAtomically(privatePickerSiteOrderCache, to: file("private_picker_site_order.json"))
    }

    public func pickerSiteOrder() -> [String] {
        isPrivateSpaceActive ? privatePickerSiteOrder() : publicPickerSiteOrder()
    }

    public func savePickerSiteOrder(_ order: [String]) {
        if isPrivateSpaceActive {
            savePrivatePickerSiteOrder(order)
        } else {
            savePublicPickerSiteOrder(order)
        }
    }

    public func publicPickerRemovedSites() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return pickerRemovedSitesCache
    }

    public func savePublicPickerRemovedSites(_ ids: [String]) {
        lock.lock()
        defer { lock.unlock() }
        pickerRemovedSitesCache = ids
        bumpConfigVersionLocked()
        writeCodableAtomically(pickerRemovedSitesCache, to: file("picker_removed_sites.json"))
    }

    public func privatePickerRemovedSites() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return privatePickerRemovedSitesCache
    }

    public func savePrivatePickerRemovedSites(_ ids: [String]) {
        lock.lock()
        defer { lock.unlock() }
        privatePickerRemovedSitesCache = ids
        bumpConfigVersionLocked()
        writeCodableAtomically(privatePickerRemovedSitesCache, to: file("private_picker_removed_sites.json"))
    }

    public func pickerRemovedSites() -> [String] {
        isPrivateSpaceActive ? privatePickerRemovedSites() : publicPickerRemovedSites()
    }

    public func savePickerRemovedSites(_ ids: [String]) {
        if isPrivateSpaceActive {
            savePrivatePickerRemovedSites(ids)
        } else {
            savePublicPickerRemovedSites(ids)
        }
    }

    // MARK: - Source & Multi-Depot Health Probe Persistence

    public func siteHealthResults() -> [String: SiteHealthProbeResult] {
        lock.lock()
        defer { lock.unlock() }
        return siteHealthResultsCache
    }

    public func saveSiteHealthResults(_ results: [String: SiteHealthProbeResult]) {
        lock.lock()
        defer { lock.unlock() }
        siteHealthResultsCache = results
        writeCodableAtomically(siteHealthResultsCache, to: file("site_health_results.json"))
    }

    public func clearSiteHealthResults() {
        lock.lock()
        defer { lock.unlock() }
        siteHealthResultsCache = [:]
        scheduleFileRemoval(at: file("site_health_results.json"))
    }

    public func depotHealthResults() -> [String: DepotHealthProbeResult] {
        lock.lock()
        defer { lock.unlock() }
        return depotHealthResultsCache
    }

    public func saveDepotHealthResults(_ results: [String: DepotHealthProbeResult]) {
        lock.lock()
        defer { lock.unlock() }
        depotHealthResultsCache = results
        writeCodableAtomically(depotHealthResultsCache, to: file("depot_health_results.json"))
    }

    public func clearDepotHealthResults() {
        lock.lock()
        defer { lock.unlock() }
        depotHealthResultsCache = [:]
        scheduleFileRemoval(at: file("depot_health_results.json"))
    }

    public func episodeScrapeOverrides() -> [String: EpisodeScrapeOverride] {
        lock.lock()
        defer { lock.unlock() }
        return episodeScrapeOverridesCache
    }

    public func saveEpisodeScrapeOverrides(_ overrides: [String: EpisodeScrapeOverride]) {
        lock.lock()
        defer { lock.unlock() }
        episodeScrapeOverridesCache = overrides.filter { !$0.value.isDefault }
        writeCodableAtomically(episodeScrapeOverridesCache, to: file("episode_scrape_overrides.json"))
    }

    public func seriesScrapeOverrides() -> [String: SeriesScrapeOverride] {
        lock.lock()
        defer { lock.unlock() }
        return seriesScrapeOverridesCache
    }

    public func saveSeriesScrapeOverrides(_ overrides: [String: SeriesScrapeOverride]) {
        lock.lock()
        defer { lock.unlock() }
        seriesScrapeOverridesCache = overrides.filter { !$0.value.isEmpty }
        writeCodableAtomically(seriesScrapeOverridesCache, to: file("series_scrape_overrides.json"))
    }

    // MARK: - Preferences

    public func publicPreferences() -> PlaybackPreferences {
        lock.lock()
        defer { lock.unlock() }
        return preferencesCache
    }

    public func privatePreferences() -> PlaybackPreferences {
        lock.lock()
        defer { lock.unlock() }
        return privatePreferencesCache
    }

    public func preferences() -> PlaybackPreferences {
        isPrivateSpaceActive ? privatePreferences() : publicPreferences()
    }

    public func updatePublicPreferences(_ transform: (inout PlaybackPreferences) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        let previous = preferencesCache
        var next = previous
        transform(&next)
        preferencesCache = next
        if next.selectedSiteKey != previous.selectedSiteKey
            || next.preferredSiteKey != previous.preferredSiteKey
            || next.netdiskDriveOrder != previous.netdiskDriveOrder
            || next.prioritizeLoggedInDrives != previous.prioritizeLoggedInDrives
            || next.liveAutoCategorize != previous.liveAutoCategorize
            || next.liveHideUnreachable != previous.liveHideUnreachable
        {
            bumpConfigVersionLocked()
        }
        writeCodableAtomically(preferencesCache, to: file("preferences.json"))
    }

    public func updatePrivatePreferences(_ transform: (inout PlaybackPreferences) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        let previous = privatePreferencesCache
        var next = previous
        transform(&next)
        privatePreferencesCache = next
        if next.selectedSiteKey != previous.selectedSiteKey
            || next.preferredSiteKey != previous.preferredSiteKey
            || next.netdiskDriveOrder != previous.netdiskDriveOrder
            || next.prioritizeLoggedInDrives != previous.prioritizeLoggedInDrives
            || next.liveAutoCategorize != previous.liveAutoCategorize
            || next.liveHideUnreachable != previous.liveHideUnreachable
        {
            bumpConfigVersionLocked()
        }
        writeCodableAtomically(privatePreferencesCache, to: file("private_preferences.json"))
    }

    public func updatePreferences(_ transform: (inout PlaybackPreferences) -> Void) {
        if isPrivateSpaceActive {
            updatePrivatePreferences(transform)
        } else {
            updatePublicPreferences(transform)
        }
    }

    // MARK: - User Profile & Custom Avatar

    public func publicUserProfile() -> UserProfile {
        lock.lock()
        defer { lock.unlock() }
        return userProfileCache
    }

    public func privateUserProfile() -> UserProfile {
        lock.lock()
        defer { lock.unlock() }
        return privateUserProfileCache
    }

    public func userProfile() -> UserProfile {
        isPrivateSpaceActive ? privateUserProfile() : publicUserProfile()
    }

    public func updatePublicUserProfile(_ transform: (inout UserProfile) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var next = userProfileCache
        transform(&next)
        next.updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        userProfileCache = UserProfile(
            nickname: next.nickname,
            bio: next.bio,
            presetAvatarId: next.presetAvatarId,
            customAvatarFileName: next.customAvatarFileName,
            updatedAtMs: next.updatedAtMs
        )
        writeCodableAtomically(userProfileCache, to: file("user_profile.json"))
    }

    public func updatePrivateUserProfile(_ transform: (inout UserProfile) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var next = privateUserProfileCache
        transform(&next)
        next.updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        privateUserProfileCache = UserProfile(
            nickname: next.nickname,
            bio: next.bio,
            presetAvatarId: next.presetAvatarId,
            customAvatarFileName: next.customAvatarFileName,
            updatedAtMs: next.updatedAtMs
        )
        writeCodableAtomically(privateUserProfileCache, to: file("private_user_profile.json"))
    }

    public func updateUserProfile(_ transform: (inout UserProfile) -> Void) {
        if isPrivateSpaceActive {
            updatePrivateUserProfile(transform)
        } else {
            updatePublicUserProfile(transform)
        }
    }

    @discardableResult
    public func saveCustomAvatarImageData(_ data: Data) -> URL? {
        let isPrivActive = isPrivateSpaceActive
        lock.lock()
        defer { lock.unlock() }
        guard !data.isEmpty else { return nil }
        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        let fileName = isPrivActive ? "private_user_profile_avatar.jpg" : "user_profile_avatar.jpg"
        let targetUrl = file(fileName)
        do {
            try data.write(to: targetUrl, options: [.atomic])
            if isPrivActive {
                var next = privateUserProfileCache
                next.customAvatarFileName = fileName
                next.updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000.0)
                privateUserProfileCache = next
                writeCodableAtomically(privateUserProfileCache, to: file("private_user_profile.json"))
            } else {
                var next = userProfileCache
                next.customAvatarFileName = fileName
                next.updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000.0)
                userProfileCache = next
                writeCodableAtomically(userProfileCache, to: file("user_profile.json"))
            }
            return targetUrl
        } catch {
            return nil
        }
    }

    public func customAvatarFileURL() -> URL? {
        let isPrivActive = isPrivateSpaceActive
        lock.lock()
        let fileName = isPrivActive ? privateUserProfileCache.customAvatarFileName : userProfileCache.customAvatarFileName
        lock.unlock()
        guard let fileName, !fileName.isEmpty else { return nil }
        let url = file(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func removeCustomAvatar() {
        let isPrivActive = isPrivateSpaceActive
        lock.lock()
        defer { lock.unlock() }
        if isPrivActive {
            if let fileName = privateUserProfileCache.customAvatarFileName, !fileName.isEmpty {
                try? FileManager.default.removeItem(at: file(fileName))
            }
            var next = privateUserProfileCache
            next.customAvatarFileName = nil
            next.updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000.0)
            privateUserProfileCache = next
            writeCodableAtomically(privateUserProfileCache, to: file("private_user_profile.json"))
        } else {
            if let fileName = userProfileCache.customAvatarFileName, !fileName.isEmpty {
                try? FileManager.default.removeItem(at: file(fileName))
            }
            var next = userProfileCache
            next.customAvatarFileName = nil
            next.updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000.0)
            userProfileCache = next
            writeCodableAtomically(userProfileCache, to: file("user_profile.json"))
        }
    }

    public func setEmbyAccessToken(_ token: String, forAccountId accountId: String) {
        let key = "emby_token_\(accountId)"
        if token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try? deleteCachedKeychain(forAccount: key)
        } else {
            try? setCachedKeychainString(token, forAccount: key)
        }
    }

    public func embyAccessToken(forAccountId accountId: String) -> String? {
        let key = "emby_token_\(accountId)"
        guard let token = cachedKeychainString(forAccount: key), !token.isEmpty else {
            return nil
        }
        return token
    }

    // MARK: - Danmaku, AI, Media Libraries & Downloads

    public func publicDanmuSettings() -> DanmuSettings {
        lock.lock()
        defer { lock.unlock() }
        return danmuSettingsCache
    }

    public func savePublicDanmuSettings(_ settings: DanmuSettings) {
        lock.lock()
        defer { lock.unlock() }
        danmuSettingsCache = settings
        var sanitized = settings
        sanitized.appSecret = ""
        writeCodableAtomically(sanitized, to: file("danmu_settings.json"))
        if settings.appSecret.isEmpty {
            try? deleteCachedKeychain(forAccount: Self.accountDanmuAppSecret)
        } else {
            try? setCachedKeychainString(settings.appSecret, forAccount: Self.accountDanmuAppSecret)
        }
    }

    public func privateDanmuSettings() -> DanmuSettings {
        lock.lock()
        defer { lock.unlock() }
        return privateDanmuSettingsCache
    }

    public func savePrivateDanmuSettings(_ settings: DanmuSettings) {
        lock.lock()
        defer { lock.unlock() }
        privateDanmuSettingsCache = settings
        var sanitized = settings
        sanitized.appSecret = ""
        writeCodableAtomically(sanitized, to: file("private_danmu_settings.json"))
        if settings.appSecret.isEmpty {
            try? deleteCachedKeychain(forAccount: Self.accountPrivateDanmuAppSecret)
        } else {
            try? setCachedKeychainString(settings.appSecret, forAccount: Self.accountPrivateDanmuAppSecret)
        }
    }

    public func danmuSettings() -> DanmuSettings {
        isPrivateSpaceActive ? privateDanmuSettings() : publicDanmuSettings()
    }

    public func saveDanmuSettings(_ settings: DanmuSettings) {
        if isPrivateSpaceActive {
            savePrivateDanmuSettings(settings)
        } else {
            savePublicDanmuSettings(settings)
        }
    }

    public func danmuAuthHints() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return danmuAuthHintsCache
    }

    public func saveDanmuAuthHints(_ hints: [String]) {
        lock.lock()
        defer { lock.unlock() }
        danmuAuthHintsCache = hints
        writeCodableAtomically(danmuAuthHintsCache, to: file("danmu_auth_hints.json"))
    }

    public func danmuSyncDocument() -> DanmuSourceSyncDocument {
        lock.lock()
        defer { lock.unlock() }
        return danmuSyncDocCache
    }

    public func danmuSyncBase() -> DanmuSourceSyncDocument? {
        lock.lock()
        defer { lock.unlock() }
        return danmuSyncBaseDocCache
    }

    public func saveDanmuSyncBase(_ base: DanmuSourceSyncDocument?) {
        lock.lock()
        defer { lock.unlock() }
        danmuSyncBaseDocCache = base
        let baseUrl = file("danmu_sync_base.json")
        if let base = base {
            writeCodableAtomically(base, to: baseUrl)
        } else {
            scheduleFileRemoval(at: baseUrl)
        }
    }

    public func danmuSyncBaseDocument() -> DanmuSourceSyncDocument {
        lock.lock()
        defer { lock.unlock() }
        return danmuSyncBaseDocCache ?? DanmuSourceSyncDocument()
    }

    public func saveDanmuSyncDocuments(current: DanmuSourceSyncDocument, base: DanmuSourceSyncDocument? = nil) {
        lock.lock()
        defer { lock.unlock() }
        danmuSyncDocCache = current
        writeCodableAtomically(danmuSyncDocCache, to: file("danmu_sync_doc.json"))
        if let base = base {
            danmuSyncBaseDocCache = base
            writeCodableAtomically(base, to: file("danmu_sync_base.json"))
        }
    }

    public func aiConfig() -> AiConfig {
        lock.lock()
        defer { lock.unlock() }
        return aiConfigCache
    }

    public func saveAiConfig(_ config: AiConfig) {
        lock.lock()
        defer { lock.unlock() }
        aiConfigCache = config
        writeCodableAtomically(aiConfigCache, to: file("ai_config.json"))
    }

    public func aiProfiles() -> [AiProviderProfile] {
        lock.lock()
        defer { lock.unlock() }
        return aiProfilesCache
    }

    public func saveAiProfiles(_ profiles: [AiProviderProfile]) {
        lock.lock()
        defer { lock.unlock() }
        aiProfilesCache = profiles
        writeCodableAtomically(aiProfilesCache, to: file("ai_profiles.json"))
    }

    public func aiUsage() -> AiUsageSummary {
        lock.lock()
        defer { lock.unlock() }
        return aiUsageCache
    }

    public func saveAiUsage(_ usage: AiUsageSummary) {
        lock.lock()
        defer { lock.unlock() }
        aiUsageCache = usage
        hasSavedAiUsageCache = true
        writeCodableAtomically(aiUsageCache, to: file("ai_usage.json"))
    }

    public func aiUsageSummary() -> AiUsageSummary? {
        lock.lock()
        defer { lock.unlock() }
        if !hasSavedAiUsageCache
            && aiUsageCache.monthKey.isEmpty
            && aiUsageCache.promptTokens == 0
            && aiUsageCache.completionTokens == 0
            && aiUsageCache.requestCount == 0
        {
            return nil
        }
        return aiUsageCache
    }

    public func saveAiUsageSummary(_ summary: AiUsageSummary?) {
        lock.lock()
        defer { lock.unlock() }
        let usageUrl = file("ai_usage.json")
        if let summary = summary {
            aiUsageCache = summary
            hasSavedAiUsageCache = true
            writeCodableAtomically(summary, to: usageUrl)
        } else {
            aiUsageCache = AiUsageSummary()
            hasSavedAiUsageCache = false
            scheduleFileRemoval(at: usageUrl)
        }
    }

    public func aiSecret(forProfileId profileId: String? = nil) -> String {
        let key = profileId.map { "marco_ai_profile_secret_\($0)" } ?? Self.accountAiApiKey
        guard let data = cachedKeychainData(forAccount: key) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    public func setAiSecret(_ secret: String, forProfileId profileId: String? = nil) throws {
        let key = profileId.map { "marco_ai_profile_secret_\($0)" } ?? Self.accountAiApiKey
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteCachedKeychain(forAccount: key)
        } else {
            try setCachedKeychainString(trimmed, forAccount: key)
        }
    }

    public func aiProviderInstances() -> [AiProviderInstance] {
        aiProfiles()
    }

    public func saveAiProviderInstances(_ instances: [AiProviderInstance]) {
        saveAiProfiles(instances)
    }

    public func aiOAuthTokenBundle(forInstanceId instanceId: String) -> AiOAuthTokenBundle? {
        let cleanId = instanceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return nil }
        let account = "marco_ai_instance_oauth_\(cleanId)"
        guard let data = cachedKeychainData(forAccount: account), !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(AiOAuthTokenBundle.self, from: data)
    }

    public func saveAiOAuthTokenBundle(_ bundle: AiOAuthTokenBundle?, forInstanceId instanceId: String) throws {
        let cleanId = instanceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return }
        let account = "marco_ai_instance_oauth_\(cleanId)"
        guard let bundle else {
            try deleteCachedKeychain(forAccount: account)
            return
        }
        let encoded = try JSONEncoder().encode(bundle)
        try setCachedKeychainData(encoded, forAccount: account)
    }

    public func clearAiCredentials(forInstanceId instanceId: String) {
        let cleanId = instanceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return }
        try? deleteCachedKeychain(forAccount: "marco_ai_profile_secret_\(cleanId)")
        try? deleteCachedKeychain(forAccount: "marco_ai_instance_oauth_\(cleanId)")
    }

    public func aiOAuthSessionJson() -> String? {
        guard let raw = cachedKeychainString(forAccount: Self.accountAiOAuthSession) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func saveAiOAuthSessionJson(_ json: String?) {
        let trimmed = json?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            try? deleteCachedKeychain(forAccount: Self.accountAiOAuthSession)
        } else {
            try? setCachedKeychainString(trimmed, forAccount: Self.accountAiOAuthSession)
        }
    }

    public func aiLabPasscodeToken() -> String? {
        guard let raw = cachedKeychainString(forAccount: Self.accountAiLabToken) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func saveAiLabPasscodeToken(_ token: String?) {
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            try? deleteCachedKeychain(forAccount: Self.accountAiLabToken)
        } else {
            try? setCachedKeychainString(trimmed, forAccount: Self.accountAiLabToken)
        }
    }

    public func publicTmdbApiKey() -> String {
        guard let raw = cachedKeychainString(forAccount: Self.tmdbApiKeyAccount) else {
            return ""
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func savePublicTmdbApiKey(_ rawKey: String) {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try? deleteCachedKeychain(forAccount: Self.tmdbApiKeyAccount)
        } else {
            try? setCachedKeychainString(trimmed, forAccount: Self.tmdbApiKeyAccount)
        }
        if self === Self.shared {
            DohResolver.shared.clearCache()
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
            StylizedTitleLogoService.shared.clearAllCaches()
        }
    }

    public func privateTmdbApiKey() -> String {
        guard let raw = cachedKeychainString(forAccount: Self.privateTmdbApiKeyAccount) else {
            return ""
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func savePrivateTmdbApiKey(_ rawKey: String) {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try? deleteCachedKeychain(forAccount: Self.privateTmdbApiKeyAccount)
        } else {
            try? setCachedKeychainString(trimmed, forAccount: Self.privateTmdbApiKeyAccount)
        }
        if self === Self.shared {
            DohResolver.shared.clearCache()
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
            StylizedTitleLogoService.shared.clearAllCaches()
        }
    }

    public func tmdbApiKey() -> String {
        isPrivateSpaceActive ? privateTmdbApiKey() : publicTmdbApiKey()
    }

    public func saveTmdbApiKey(_ rawKey: String) {
        if isPrivateSpaceActive {
            savePrivateTmdbApiKey(rawKey)
        } else {
            savePublicTmdbApiKey(rawKey)
        }
    }

    public var hasTmdbApiKey: Bool {
        !tmdbApiKey().isEmpty
    }

    public func tmdbApiMirror() -> String {
        preferences().tmdbApiMirror.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func tmdbImageMirror() -> String {
        preferences().tmdbImageMirror.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func setTmdbMirrors(apiMirror: String, imageMirror: String) {
        let cleanApi = apiMirror.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanImage = imageMirror.trimmingCharacters(in: .whitespacesAndNewlines)
        updatePreferences { prefs in
            prefs.tmdbApiMirror = cleanApi
            prefs.tmdbImageMirror = cleanImage
        }
        if self === Self.shared {
            DohResolver.shared.clearCache()
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
            StylizedTitleLogoService.shared.clearAllCaches()
        }
    }

    public func embyAccounts() -> [EmbyAccount] {
        lock.lock()
        defer { lock.unlock() }
        return embyAccountsCache
    }

    public func embyAccounts(isPrivate: Bool) -> [EmbyAccount] {
        lock.lock()
        defer { lock.unlock() }
        return embyAccountsCache.filter { $0.isPrivate == isPrivate }
    }

    public func saveEmbyAccounts(_ accounts: [EmbyAccount]) {
        lock.lock()
        defer { lock.unlock() }
        embyAccountsCache = accounts
        syncMetadataTrackersLocked()
        bumpConfigVersionLocked()
        writeCodableAtomically(embyAccountsCache, to: file("emby_accounts.json"))
        persistPrivacyMetaLocked()
    }

    public func upsertEmbyAccount(_ account: EmbyAccount) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = embyAccountsCache.firstIndex(where: { $0.key == account.key && $0.isPrivate == account.isPrivate }) {
            embyAccountsCache[idx] = account
        } else {
            embyAccountsCache.append(account)
        }
        syncMetadataTrackersLocked()
        bumpConfigVersionLocked()
        writeCodableAtomically(embyAccountsCache, to: file("emby_accounts.json"))
        persistPrivacyMetaLocked()
    }

    public func deleteEmbyAccount(key: String) {
        lock.lock()
        defer { lock.unlock() }
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { return }
        embyAccountsCache.removeAll { $0.key == cleanKey }
        try? deleteCachedKeychain(forAccount: "emby_token_\(cleanKey)")
        syncMetadataTrackersLocked()
        bumpConfigVersionLocked()
        writeCodableAtomically(embyAccountsCache, to: file("emby_accounts.json"))
        persistPrivacyMetaLocked()
    }

    public func mediaLibraryAccounts() -> [MediaLibraryAccount] {
        lock.lock()
        defer { lock.unlock() }
        return mediaLibraryAccountsCache
    }

    public func mediaLibraryAccounts(isPrivate: Bool) -> [MediaLibraryAccount] {
        lock.lock()
        defer { lock.unlock() }
        return mediaLibraryAccountsCache.filter { $0.isPrivate == isPrivate }
    }

    public func saveMediaLibraryAccounts(_ accounts: [MediaLibraryAccount]) {
        lock.lock()
        defer { lock.unlock() }
        mediaLibraryAccountsCache = accounts
        syncMetadataTrackersLocked()
        bumpConfigVersionLocked()
        writeCodableAtomically(mediaLibraryAccountsCache, to: file("media_library_accounts.json"))
        persistPrivacyMetaLocked()
    }

    public func upsertMediaLibraryAccount(_ account: MediaLibraryAccount) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = mediaLibraryAccountsCache.firstIndex(where: {
            $0.kind == account.kind && $0.key == account.key && $0.isPrivate == account.isPrivate
        }) {
            mediaLibraryAccountsCache[idx] = account
        } else {
            mediaLibraryAccountsCache.append(account)
        }
        syncMetadataTrackersLocked()
        bumpConfigVersionLocked()
        writeCodableAtomically(mediaLibraryAccountsCache, to: file("media_library_accounts.json"))
        persistPrivacyMetaLocked()
    }

    public func deleteMediaLibraryAccount(kind: MediaLibraryKind, key: String) {
        lock.lock()
        defer { lock.unlock() }
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { return }
        let removed = mediaLibraryAccountsCache.filter { $0.kind == kind && $0.key == cleanKey }
        mediaLibraryAccountsCache.removeAll { $0.kind == kind && $0.key == cleanKey }
        for acc in removed {
            try? deleteCachedKeychain(forAccount: acc.secretKeychainKey)
            if acc.kind == .webdav {
                try? deleteCachedKeychain(forAccount: Self.webDavPasswordKeychainAccount(forAccountId: acc.key))
            } else if acc.kind == .smb2 {
                try? deleteCachedKeychain(forAccount: Self.smbPasswordKeychainAccount(forAccountId: acc.key))
            } else if acc.kind == .alist {
                try? deleteCachedKeychain(forAccount: Self.alistPasswordKeychainAccount(forAccountId: acc.key))
            }
        }
        syncMetadataTrackersLocked()
        bumpConfigVersionLocked()
        writeCodableAtomically(mediaLibraryAccountsCache, to: file("media_library_accounts.json"))
        persistPrivacyMetaLocked()
    }

    public func personalCloudAccounts() -> [PersonalCloudAccount] {
        lock.lock()
        defer { lock.unlock() }
        return personalCloudAccountsCache
    }

    public func savePersonalCloudAccounts(_ accounts: [PersonalCloudAccount]) {
        lock.lock()
        defer { lock.unlock() }
        personalCloudAccountsCache = accounts
        bumpConfigVersionLocked()
        writeCodableAtomically(personalCloudAccountsCache, to: file("personal_cloud_accounts.json"))
    }

    public static func webDavPasswordKeychainAccount(forAccountId accountId: String) -> String {
        "media_webdav_pass_\(accountId)"
    }

    public static func smbPasswordKeychainAccount(forAccountId accountId: String) -> String {
        "media_smb_pass_\(accountId)"
    }

    public static func alistPasswordKeychainAccount(forAccountId accountId: String) -> String {
        "media_alist_pass_\(accountId)"
    }

    private var mediaDeviceIdsCache: [String: String]?

    public func embyDeviceId() -> String {
        persistedMediaDeviceId(key: "emby_device_id", prefix: "marco-ios-")
    }

    public func plexClientIdentifier() -> String {
        persistedMediaDeviceId(key: "plex_client_id", prefix: "marco-plex-")
    }

    private func persistedMediaDeviceId(key: String, prefix: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        let url = file("media_device_ids.json")
        var map: [String: String]
        if let cached = mediaDeviceIdsCache {
            map = cached
        } else if let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode([String: String].self, from: data)
        {
            map = decoded
            mediaDeviceIdsCache = decoded
        } else {
            map = [:]
            mediaDeviceIdsCache = [:]
        }
        if let existing = map[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !existing.isEmpty {
            return existing
        }
        let generated = prefix + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        map[key] = generated
        mediaDeviceIdsCache = map
        writeCodableAtomically(map, to: url)
        return generated
    }

    public func mediaWebDavPassword(forAccountId accountId: String) -> String? {
        let key = Self.webDavPasswordKeychainAccount(forAccountId: accountId)
        if let str = cachedKeychainString(forAccount: key), !str.isEmpty {
            return str
        }
        let legacyKey = "medialib_secret_\(MediaLibraryKind.webdav.rawValue)_\(accountId)"
        if let str = cachedKeychainString(forAccount: legacyKey), !str.isEmpty {
            return str
        }
        return nil
    }

    public func setMediaWebDavPassword(_ password: String?, forAccountId accountId: String) throws {
        let key = Self.webDavPasswordKeychainAccount(forAccountId: accountId)
        if let pass = password, !pass.isEmpty {
            try setCachedKeychainString(pass, forAccount: key)
        } else {
            try deleteCachedKeychain(forAccount: key)
        }
    }

    public func mediaSmbPassword(forAccountId accountId: String) -> String? {
        let key = Self.smbPasswordKeychainAccount(forAccountId: accountId)
        if let str = cachedKeychainString(forAccount: key), !str.isEmpty {
            return str
        }
        let legacyKey = "medialib_secret_\(MediaLibraryKind.smb2.rawValue)_\(accountId)"
        if let str = cachedKeychainString(forAccount: legacyKey), !str.isEmpty {
            return str
        }
        return nil
    }

    public func setMediaSmbPassword(_ password: String?, forAccountId accountId: String) throws {
        let key = Self.smbPasswordKeychainAccount(forAccountId: accountId)
        if let pass = password, !pass.isEmpty {
            try setCachedKeychainString(pass, forAccount: key)
        } else {
            try deleteCachedKeychain(forAccount: key)
        }
    }

    public func mediaAListPassword(forAccountId accountId: String) -> String? {
        let key = Self.alistPasswordKeychainAccount(forAccountId: accountId)
        if let str = cachedKeychainString(forAccount: key), !str.isEmpty {
            return str
        }
        return nil
    }

    public func setMediaAListPassword(_ password: String?, forAccountId accountId: String) throws {
        let key = Self.alistPasswordKeychainAccount(forAccountId: accountId)
        if let pass = password, !pass.isEmpty {
            try setCachedKeychainString(pass, forAccount: key)
        } else {
            try deleteCachedKeychain(forAccount: key)
        }
    }

    public func mediaLibrarySecret(for account: MediaLibraryAccount) -> String {
        switch account.kind {
        case .webdav:
            if let pass = mediaWebDavPassword(forAccountId: account.key) {
                return pass
            }
        case .smb2:
            if let pass = mediaSmbPassword(forAccountId: account.key) {
                return pass
            }
        default:
            break
        }
        guard let data = cachedKeychainData(forAccount: account.secretKeychainKey) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    public func setMediaLibrarySecret(_ secret: String, for account: MediaLibraryAccount) throws {
        switch account.kind {
        case .webdav:
            try setMediaWebDavPassword(secret.isEmpty ? nil : secret, forAccountId: account.key)
        case .smb2:
            try setMediaSmbPassword(secret.isEmpty ? nil : secret, forAccountId: account.key)
        default:
            break
        }
        if secret.isEmpty {
            try deleteCachedKeychain(forAccount: account.secretKeychainKey)
        } else {
            try setCachedKeychainString(secret, forAccount: account.secretKeychainKey)
        }
    }

    // MARK: - Security-Scoped Bookmarks & Local Imported Media Files

    public func createSecurityScopedBookmarkBase64(for url: URL) -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        if let data = try? url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            return data.base64EncodedString()
        }
        if let data = try? url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            return data.base64EncodedString()
        }
        return ""
    }

    public func resolveSecurityScopedBookmark(base64: String) -> (url: URL, isStale: Bool, refreshedBase64: String?, stopAccess: () -> Void)? {
        let trimmed = base64.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = Data(base64Encoded: trimmed) else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }
        let accessed = url.startAccessingSecurityScopedResource()
        var refreshed: String?
        if isStale,
           let nextData = try? url.bookmarkData(
               options: .minimalBookmark,
               includingResourceValuesForKeys: nil,
               relativeTo: nil
           )
        {
            refreshed = nextData.base64EncodedString()
        }
        return (url, isStale, refreshed, {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        })
    }

    public func resolveLocalAccountUrl(_ account: MediaLibraryAccount) -> (url: URL, stopAccess: () -> Void)? {
        if let b64 = account.extra["bookmarkBase64"],
           let resolved = resolveSecurityScopedBookmark(base64: b64)
        {
            if resolved.isStale, let refreshed = resolved.refreshedBase64, !refreshed.isEmpty {
                var updated = account
                updated.extra["bookmarkBase64"] = refreshed
                updated.path = resolved.url.path
                updated.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
                upsertMediaLibraryAccount(updated)
            }
            return (resolved.url, resolved.stopAccess)
        }
        let cleanPath = account.path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPath.isEmpty else { return nil }
        let fallbackUrl = URL(fileURLWithPath: cleanPath)
        let accessed = fallbackUrl.startAccessingSecurityScopedResource()
        return (fallbackUrl, {
            if accessed {
                fallbackUrl.stopAccessingSecurityScopedResource()
            }
        })
    }

    public func localImportedFiles(for account: MediaLibraryAccount) -> [LocalImportedMediaFile] {
        guard let json = account.extra["filesJson"],
              let data = json.data(using: .utf8),
              let items = try? JSONDecoder().decode([LocalImportedMediaFile].self, from: data)
        else {
            return []
        }
        return items
    }

    @discardableResult
    public func upsertLocalImportedFiles(
        _ urls: [URL],
        accountKey: String = "local_imported_videos",
        label: String = "本机影视库",
        isPrivate: Bool? = nil
    ) -> MediaLibraryAccount {
        let targetPrivate = isPrivate ?? isPrivateSpaceActive
        let existing = mediaLibraryAccounts(isPrivate: targetPrivate).first {
            $0.kind == .local && $0.key == accountKey
        }
        var files = existing.map { localImportedFiles(for: $0) } ?? []
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            let bookmarkB64 = createSecurityScopedBookmarkBase64(for: url)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
            let fileName = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fileName.isEmpty else { continue }
            let entry = LocalImportedMediaFile(
                id: "\(url.path)|\(fileName)",
                name: fileName,
                path: url.path,
                bookmarkBase64: bookmarkB64,
                sizeBytes: fileSize,
                addedAt: now
            )
            if let idx = files.firstIndex(where: { $0.path == entry.path || $0.id == entry.id }) {
                files[idx] = entry
            } else {
                files.append(entry)
            }
        }
        var extra = existing?.extra ?? [:]
        extra["mode"] = "files"
        if let encoded = try? JSONEncoder().encode(files),
           let jsonStr = String(data: encoded, encoding: .utf8)
        {
            extra["filesJson"] = jsonStr
        }
        let account = MediaLibraryAccount(
            kind: .local,
            key: accountKey,
            label: existing?.label.isEmpty == false ? existing!.label : label,
            path: existing?.path ?? "",
            extra: extra,
            updatedAt: now,
            isPrivate: targetPrivate
        )
        upsertMediaLibraryAccount(account)
        return account
    }

    public func downloadTasks() -> [DownloadTask] {
        lock.lock()
        defer { lock.unlock() }
        return downloadTasksCache.map { task in
            var copy = task
            copy.filePath = Self.remapSandboxFilePath(copy.filePath, currentDocumentsDir: documentsDirectory)
            return copy
        }
    }

    public func saveDownloadTasks(_ tasks: [DownloadTask]) {
        lock.lock()
        defer { lock.unlock() }
        downloadTasksCache = tasks.map { task in
            var copy = task
            copy.filePath = Self.remapSandboxFilePath(copy.filePath, currentDocumentsDir: documentsDirectory)
            return copy
        }
        writeCodableAtomically(downloadTasksCache, to: file("downloads.json"))
    }

    public func publicSpiderGatewayConfig() -> SpiderGatewayConfig {
        lock.lock()
        defer { lock.unlock() }
        return spiderGatewayCache
    }

    public func savePublicSpiderGatewayConfig(_ config: SpiderGatewayConfig) throws {
        lock.lock()
        spiderGatewayCache = config
        bumpConfigVersionLocked()
        var diskCopy = config
        diskCopy.token = ""
        writeCodableAtomically(diskCopy, to: file("spider_gateway.json"))
        lock.unlock()
        if config.token.isEmpty {
            try deleteCachedKeychain(forAccount: Self.accountSpiderGatewaySecret)
        } else {
            try setCachedKeychainString(config.token, forAccount: Self.accountSpiderGatewaySecret)
        }
    }

    public func privateSpiderGatewayConfig() -> SpiderGatewayConfig {
        lock.lock()
        defer { lock.unlock() }
        return privateSpiderGatewayCache
    }

    public func savePrivateSpiderGatewayConfig(_ config: SpiderGatewayConfig) throws {
        lock.lock()
        privateSpiderGatewayCache = config
        bumpConfigVersionLocked()
        var diskCopy = config
        diskCopy.token = ""
        writeCodableAtomically(diskCopy, to: file("private_spider_gateway.json"))
        lock.unlock()
        if config.token.isEmpty {
            try deleteCachedKeychain(forAccount: Self.accountPrivateSpiderGatewaySecret)
        } else {
            try setCachedKeychainString(config.token, forAccount: Self.accountPrivateSpiderGatewaySecret)
        }
    }

    public func spiderGatewayConfig() -> SpiderGatewayConfig {
        isPrivateSpaceActive ? privateSpiderGatewayConfig() : publicSpiderGatewayConfig()
    }

    public func saveSpiderGatewayConfig(_ config: SpiderGatewayConfig) throws {
        if isPrivateSpaceActive {
            try savePrivateSpiderGatewayConfig(config)
        } else {
            try savePublicSpiderGatewayConfig(config)
        }
    }

    // MARK: - Tombstones & Sync Snapshots

    public func tombstones() -> [String: Int64] {
        lock.lock()
        defer { lock.unlock() }
        return tombstonesCache
    }

    public func saveTombstones(_ tombstones: [String: Int64]) {
        lock.lock()
        defer { lock.unlock() }
        tombstonesCache = tombstones
        boundTombstonesLocked()
        writeCodableAtomically(tombstonesCache, to: file("tombstones.json"))
    }

    internal func captureSyncSnapshot() -> SyncStorageSnapshot {
        lock.lock()
        defer { lock.unlock() }
        syncMetadataTrackersLocked()
        return SyncStorageSnapshot(
            subscriptions: subscriptionsCache,
            watchHistory: historyCache,
            favorites: favoritesCache,
            tombstones: tombstonesCache,
            embyAccounts: embyAccountsCache,
            knownPrivateSubscriptionIds: knownPrivateSubscriptionIdsCache,
            knownPrivateSiteKeys: knownPrivateSiteKeysCache,
            ambiguousLegacyRawKeys: ambiguousLegacyRawKeysCache,
            transitionedToPrivateSubIds: transitionedToPrivateSubIdsCache,
            transitionedToPrivateSiteKeys: transitionedToPrivateSiteKeysCache,
            version: mutationVersionCounter
        )
    }

    internal func commitSyncTransform<Result>(
        _ transform: (SyncStorageSnapshot) throws -> (
            subscriptions: [SubscriptionEntry],
            watchHistory: [WatchHistoryItem],
            favorites: [FavoriteItem],
            tombstones: [String: Int64],
            embyAccounts: [EmbyAccount],
            result: Result
        )
    ) throws -> Result {
        lock.lock()
        defer { lock.unlock() }
        syncMetadataTrackersLocked()
        let live = SyncStorageSnapshot(
            subscriptions: subscriptionsCache,
            watchHistory: historyCache,
            favorites: favoritesCache,
            tombstones: tombstonesCache,
            embyAccounts: embyAccountsCache,
            knownPrivateSubscriptionIds: knownPrivateSubscriptionIdsCache,
            knownPrivateSiteKeys: knownPrivateSiteKeysCache,
            ambiguousLegacyRawKeys: ambiguousLegacyRawKeysCache,
            transitionedToPrivateSubIds: transitionedToPrivateSubIdsCache,
            transitionedToPrivateSiteKeys: transitionedToPrivateSiteKeysCache,
            version: mutationVersionCounter
        )
        let outcome = try transform(live)
        let previousSubs = subscriptionsCache
        subscriptionsCache = outcome.subscriptions
        historyCache = Array(outcome.watchHistory.prefix(CmsParser.maxHistoryEntries))
        favoritesCache = Array(outcome.favorites.prefix(CmsParser.maxFavoriteEntries))
        tombstonesCache = outcome.tombstones
        embyAccountsCache = outcome.embyAccounts
        pruneParsedSubscriptionCacheLocked()
        syncMetadataTrackersLocked(additionalSubs: previousSubs.filter { prev in
            !outcome.subscriptions.contains(where: { $0.id == prev.id })
        })
        boundTombstonesLocked()
        bumpConfigVersionLocked()
        persistAllFilesLocked()
        return outcome.result
    }

    // MARK: - Keychain Read-Through Memory Cache & Credentials

    private func cachedKeychainData(forAccount account: String) -> Data? {
        keychainCacheLock.lock()
        if let entry = keychainMemCache[account] {
            keychainCacheLock.unlock()
            return entry
        }
        keychainCacheLock.unlock()

        do {
            let fetched = try keychain.data(forAccount: account)
            keychainCacheLock.lock()
            if let existingEntry = keychainMemCache[account] {
                keychainCacheLock.unlock()
                return existingEntry
            }
            keychainMemCache.updateValue(fetched, forKey: account)
            keychainCacheLock.unlock()
            return fetched
        } catch {
            return nil
        }
    }

    private func cachedKeychainString(forAccount account: String) -> String? {
        guard let data = cachedKeychainData(forAccount: account) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func setCachedKeychainData(_ data: Data, forAccount account: String) throws {
        try keychain.setData(data, forAccount: account)
        keychainCacheLock.lock()
        keychainMemCache.updateValue(data, forKey: account)
        keychainCacheLock.unlock()
    }

    private func setCachedKeychainString(_ value: String, forAccount account: String) throws {
        try setCachedKeychainData(Data(value.utf8), forAccount: account)
    }

    private func deleteCachedKeychain(forAccount account: String) throws {
        try keychain.removeData(forAccount: account)
        keychainCacheLock.lock()
        keychainMemCache.updateValue(Data?.none, forKey: account)
        keychainCacheLock.unlock()
    }

    /// Prewarms all hot Keychain credentials (including explicit negative misses) on a `.utility` background queue
    /// so subsequent 120Hz main-thread queries perform zero `SecItemCopyMatching` Mach IPCs.
    public func prewarmKeychainCacheInBackground() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            for provider in NetdiskProvider.defaultOrder {
                _ = self.cachedKeychainData(forAccount: provider.keychainKey)
                _ = self.cachedKeychainData(forAccount: "netdisk.\(provider.rawValue)")
                _ = self.cachedKeychainData(forAccount: Self.privateNetdiskKeychainAccount(for: provider.rawValue))
            }
            _ = self.loadWebDavConfig()
            _ = self.cachedKeychainData(forAccount: Self.tmdbApiKeyAccount)
            _ = self.cachedKeychainData(forAccount: Self.privateTmdbApiKeyAccount)
            _ = self.cachedKeychainData(forAccount: Self.accountPrivacyPin)
            _ = self.cachedKeychainData(forAccount: Self.accountAiApiKey)
            _ = self.cachedKeychainData(forAccount: Self.accountAiOAuthSession)
            _ = self.cachedKeychainData(forAccount: Self.accountAiLabToken)
            _ = self.cachedKeychainData(forAccount: Self.accountDanmuAppSecret)
            _ = self.cachedKeychainData(forAccount: Self.accountPrivateDanmuAppSecret)
            _ = self.cachedKeychainData(forAccount: Self.accountSpiderGatewaySecret)
            _ = self.cachedKeychainData(forAccount: Self.accountPrivateSpiderGatewaySecret)
        }
    }

    private static func netdiskAccountKey(for driveKey: String) -> String {
        if let provider = NetdiskProvider.fromKey(driveKey) {
            return provider.keychainKey
        }
        return "netdisk.\(driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    public func setPublicNetdiskCredential(_ credential: String, for provider: NetdiskProvider) throws {
        try setPublicNetdiskCredential(credential, for: provider.rawValue)
    }

    public func setPublicNetdiskCredential(_ credential: String, for driveKey: String) throws {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let provider = NetdiskProvider.fromKey(rawKey) else {
            throw MarcoError.invalidFormat("不支持的网盘类型：\(driveKey)")
        }
        let canonicalKey = provider.rawValue
        let normalized = try NetdiskSessionValidator.validateCredential(driveKey: canonicalKey, rawCredential: credential)
        try setCachedKeychainString(normalized, forAccount: provider.keychainKey)
        try? deleteCachedKeychain(forAccount: "netdisk.\(canonicalKey)")
        if rawKey != canonicalKey {
            try? deleteCachedKeychain(forAccount: "netdisk.\(rawKey)")
        }
        bumpConfigVersion()
    }

    public func setPrivateNetdiskCredential(_ credential: String, for provider: NetdiskProvider) throws {
        try setPrivateNetdiskCredential(credential, for: provider.rawValue)
    }

    public func setPrivateNetdiskCredential(_ credential: String, for driveKey: String) throws {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let provider = NetdiskProvider.fromKey(rawKey) else {
            throw MarcoError.invalidFormat("不支持的网盘类型：\(driveKey)")
        }
        let canonicalKey = provider.rawValue
        let normalized = try NetdiskSessionValidator.validateCredential(driveKey: canonicalKey, rawCredential: credential)
        try setCachedKeychainString(normalized, forAccount: Self.privateNetdiskKeychainAccount(for: canonicalKey))
        bumpConfigVersion()
    }

    public func setNetdiskCredential(_ credential: String, for provider: NetdiskProvider) throws {
        try setNetdiskCredential(credential, for: provider.rawValue)
    }

    public func setNetdiskCredential(_ credential: String, for driveKey: String) throws {
        if isPrivateSpaceActive {
            try setPrivateNetdiskCredential(credential, for: driveKey)
        } else {
            try setPublicNetdiskCredential(credential, for: driveKey)
        }
    }

    public func publicNetdiskCredential(for provider: NetdiskProvider) -> String {
        publicNetdiskCredential(for: provider.rawValue)
    }

    public func publicNetdiskCredential(for driveKey: String) -> String {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let provider = NetdiskProvider.fromKey(rawKey) else { return "" }
        let canonicalKey = provider.rawValue
        let primaryAccount = provider.keychainKey
        if let raw = cachedKeychainString(forAccount: primaryAccount),
           NetdiskSessionValidator.isUsable(driveKey: canonicalKey, credential: raw)
        {
            return raw
        }
        let legacyAccounts = ["netdisk.\(canonicalKey)", "netdisk.\(rawKey)"]
        var checked = Set<String>([primaryAccount])
        for legacyAccount in legacyAccounts where checked.insert(legacyAccount).inserted {
            if let raw = cachedKeychainString(forAccount: legacyAccount),
               NetdiskSessionValidator.isUsable(driveKey: canonicalKey, credential: raw)
            {
                return raw
            }
        }
        return ""
    }

    public func privateNetdiskCredential(for provider: NetdiskProvider) -> String {
        privateNetdiskCredential(for: provider.rawValue)
    }

    public func privateNetdiskCredential(for driveKey: String) -> String {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let provider = NetdiskProvider.fromKey(rawKey) else { return "" }
        let canonicalKey = provider.rawValue
        let account = Self.privateNetdiskKeychainAccount(for: canonicalKey)
        if let raw = cachedKeychainString(forAccount: account),
           NetdiskSessionValidator.isUsable(driveKey: canonicalKey, credential: raw)
        {
            return raw
        }
        return ""
    }

    public func netdiskCredential(for provider: NetdiskProvider, isPrivate: Bool) -> String {
        netdiskCredential(for: provider.rawValue, isPrivate: isPrivate)
    }

    public func netdiskCredential(for driveKey: String, isPrivate: Bool) -> String {
        isPrivate ? privateNetdiskCredential(for: driveKey) : publicNetdiskCredential(for: driveKey)
    }

    public func netdiskCredential(for provider: NetdiskProvider) -> String {
        netdiskCredential(for: provider.rawValue)
    }

    public func netdiskCredential(for driveKey: String) -> String {
        netdiskCredential(for: driveKey, isPrivate: isPrivateSpaceActive)
    }

    public func removePublicNetdiskCredential(for provider: NetdiskProvider) throws {
        try removePublicNetdiskCredential(for: provider.rawValue)
    }

    public func removePublicNetdiskCredential(for driveKey: String) throws {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let canonicalKey = NetdiskProvider.fromKey(rawKey)?.rawValue ?? rawKey
        try deleteCachedKeychain(forAccount: Self.netdiskAccountKey(for: canonicalKey))
        try? deleteCachedKeychain(forAccount: "netdisk.\(canonicalKey)")
        if rawKey != canonicalKey {
            try? deleteCachedKeychain(forAccount: "netdisk.\(rawKey)")
        }
        bumpConfigVersion()
    }

    public func removePrivateNetdiskCredential(for provider: NetdiskProvider) throws {
        try removePrivateNetdiskCredential(for: provider.rawValue)
    }

    public func removePrivateNetdiskCredential(for driveKey: String) throws {
        let rawKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let canonicalKey = NetdiskProvider.fromKey(rawKey)?.rawValue ?? rawKey
        try deleteCachedKeychain(forAccount: Self.privateNetdiskKeychainAccount(for: canonicalKey))
        bumpConfigVersion()
    }

    public func removeNetdiskCredential(for provider: NetdiskProvider) throws {
        try removeNetdiskCredential(for: provider.rawValue)
    }

    public func removeNetdiskCredential(for driveKey: String) throws {
        if isPrivateSpaceActive {
            try removePrivateNetdiskCredential(for: driveKey)
        } else {
            try removePublicNetdiskCredential(for: driveKey)
        }
    }

    public func isNetdiskLoggedIn(_ provider: NetdiskProvider) -> Bool {
        isNetdiskLoggedIn(provider.rawValue)
    }

    public func isNetdiskLoggedIn(_ driveKey: String) -> Bool {
        !netdiskCredential(for: driveKey).isEmpty
    }

    public func isNetdiskLoggedIn(_ provider: NetdiskProvider, isPrivate: Bool) -> Bool {
        isNetdiskLoggedIn(provider.rawValue, isPrivate: isPrivate)
    }

    public func isNetdiskLoggedIn(_ driveKey: String, isPrivate: Bool) -> Bool {
        !netdiskCredential(for: driveKey, isPrivate: isPrivate).isEmpty
    }

    public func loggedInNetdiskDrives(isPrivate: Bool) -> [String] {
        NetdiskProvider.defaultOrder.map(\.rawValue).filter { isNetdiskLoggedIn($0, isPrivate: isPrivate) }
    }

    public func loggedInNetdiskDrives() -> [String] {
        loggedInNetdiskDrives(isPrivate: isPrivateSpaceActive)
    }

    public func loadWebDavConfig() -> WebDavConfig {
        keychainCacheLock.lock()
        if webDavConfigLoaded {
            let cached = webDavConfigCache ?? WebDavConfig()
            keychainCacheLock.unlock()
            return cached
        }
        keychainCacheLock.unlock()

        let decoded: WebDavConfig
        if let data = cachedKeychainData(forAccount: Self.accountWebDavSecret),
           let cfg = try? JSONDecoder().decode(WebDavConfig.self, from: data)
        {
            decoded = cfg
        } else {
            decoded = WebDavConfig()
        }

        keychainCacheLock.lock()
        if !webDavConfigLoaded {
            webDavConfigCache = decoded
            webDavConfigLoaded = true
        }
        let resolved = webDavConfigCache ?? decoded
        keychainCacheLock.unlock()
        return resolved
    }

    public func saveWebDavConfig(_ config: WebDavConfig) throws {
        let encoded = try JSONEncoder().encode(config)
        try setCachedKeychainData(encoded, forAccount: Self.accountWebDavSecret)
        keychainCacheLock.lock()
        webDavConfigCache = config
        webDavConfigLoaded = true
        keychainCacheLock.unlock()
    }

    public func clearWebDavConfig() {
        try? deleteCachedKeychain(forAccount: Self.accountWebDavSecret)
        keychainCacheLock.lock()
        webDavConfigCache = nil
        webDavConfigLoaded = true
        keychainCacheLock.unlock()
    }

    public func hasPrivacyPin() -> Bool {
        guard let stored = storedPrivacyPinHash(), !stored.isEmpty else { return false }
        return true
    }

    public func privacyPinExpectedLength() -> Int {
        guard let stored = storedPrivacyPinHash(), !stored.isEmpty else { return 4 }
        return PrivacyPinCrypto.expectedLength(fromStored: stored)
    }

    public func storedPrivacyPinHash() -> String? {
        guard let str = cachedKeychainString(forAccount: Self.accountPrivacyPin) else {
            return nil
        }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func setStoredPrivacyPinHashVerbatim(_ storedHash: String) throws {
        let trimmed = storedHash.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteCachedKeychain(forAccount: Self.accountPrivacyPin)
        } else {
            try setCachedKeychainString(trimmed, forAccount: Self.accountPrivacyPin)
        }
    }

    public func setPrivacyPin(_ pin: String) throws {
        let trimmed = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteCachedKeychain(forAccount: Self.accountPrivacyPin)
            return
        }
        let encoded = PrivacyPinCrypto.hashPin(trimmed)
        try setCachedKeychainString(encoded, forAccount: Self.accountPrivacyPin)
    }

    public func verifyPrivacyPin(_ pin: String) -> Bool {
        guard let stored = storedPrivacyPinHash(), !stored.isEmpty else {
            return true
        }
        let outcome = PrivacyPinCrypto.verify(input: pin, stored: stored)
        if outcome.matched && outcome.needsUpgrade {
            try? setPrivacyPin(pin)
        }
        return outcome.matched
    }

    // MARK: - Backup Export, Import & Reset

    public func exportBackupJson(exportedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) throws -> String {
        let cfg = buildMergedConfig(isPrivateActive: false, allowCache: false)
        lock.lock()
        let pubSubs = subscriptionsCache.compactMap { $0.sanitizedForPublicExport() }
        let safeHist = historyCache.filter { cfg.isPublicDisplayAllowed($0.site) }
        let safeFavs = favoritesCache.filter { cfg.isPublicDisplayAllowed($0.site) }
        var safePrefs = preferencesCache
        if cfg.isPrivateSiteKey(safePrefs.selectedSiteKey) { safePrefs.selectedSiteKey = "" }
        if cfg.isPrivateSiteKey(safePrefs.preferredSiteKey) { safePrefs.preferredSiteKey = "" }
        let payload = BackupPayload(
            exportedAt: exportedAt,
            origin: pubSubs.first?.url ?? "",
            rawConfig: pubSubs.first?.rawContent ?? "",
            subscriptions: pubSubs,
            watchHistory: safeHist,
            favorites: safeFavs,
            searchHistory: searchHistoryCache,
            preferences: safePrefs
        )
        lock.unlock()
        return try BackupCodec.encodeBackupJson(payload)
    }

    @discardableResult
    public func importBackupJson(_ rawBackup: String) throws -> CmsConfig {
        let decoded = try BackupCodec.decodeBackupJson(rawBackup)
        flushPendingDiskWrites()
        lock.lock()
        let retainedPrivateSubs = subscriptionsCache.filter { $0.isEffectivelyPrivate }
        let previousSubs = subscriptionsCache
        subscriptionsCache = decoded.subscriptions + retainedPrivateSubs
        pruneParsedSubscriptionCacheLocked()
        syncMetadataTrackersLocked(additionalSubs: previousSubs)
        let privateCfg = Self.buildOwnershipConfig(
            from: subscriptionsCache,
            knownPrivateSubscriptionIds: knownPrivateSubscriptionIdsCache,
            knownPrivateSiteKeys: knownPrivateSiteKeysCache,
            ambiguousLegacyRawKeys: ambiguousLegacyRawKeysCache,
            parsedConfigLookup: { [weak self] sub, _ in
                self?.cachedParsedSubscriptionLocked(sub)
            }
        )
        let retainedPrivateHist = historyCache.filter { privateCfg.isPrivateSiteKey($0.site) }
        let retainedPrivateFavs = favoritesCache.filter { privateCfg.isPrivateSiteKey($0.site) }
        let incomingPublicHist = decoded.watchHistory.filter { !privateCfg.isPrivateSiteKey($0.site) }
        let incomingPublicFavs = decoded.favorites.filter { !privateCfg.isPrivateSiteKey($0.site) }
        historyCache = Array((incomingPublicHist + retainedPrivateHist).prefix(CmsParser.maxHistoryEntries))
        favoritesCache = Array((incomingPublicFavs + retainedPrivateFavs).prefix(CmsParser.maxFavoriteEntries))
        searchHistoryCache = Array(decoded.searchHistory.prefix(24))
        var mergedPrefs = decoded.preferences
        mergedPrefs.iosPlayerToolbarItems = preferencesCache.iosPlayerToolbarItems
        mergedPrefs.doubleTapLeftAction = preferencesCache.doubleTapLeftAction
        mergedPrefs.doubleTapCenterAction = preferencesCache.doubleTapCenterAction
        mergedPrefs.doubleTapRightAction = preferencesCache.doubleTapRightAction
        mergedPrefs.playerAlwaysShowClock = preferencesCache.playerAlwaysShowClock
        mergedPrefs.defaultAspectMode = preferencesCache.defaultAspectMode
        mergedPrefs.iosEngineMode = preferencesCache.iosEngineMode
        mergedPrefs.preferredDecoderTier = preferencesCache.preferredDecoderTier
        mergedPrefs.hdrToneMapping = preferencesCache.hdrToneMapping
        mergedPrefs.vocalLoudness = preferencesCache.vocalLoudness
        mergedPrefs.anime4kLightweight = preferencesCache.anime4kLightweight
        mergedPrefs.iosMpvLargeBuffer = preferencesCache.iosMpvLargeBuffer
        mergedPrefs.tmdbApiMirror = preferencesCache.tmdbApiMirror
        mergedPrefs.tmdbImageMirror = preferencesCache.tmdbImageMirror
        preferencesCache = mergedPrefs
        bumpConfigVersionLocked()
        persistAllFilesLocked()
        lock.unlock()
        flushPendingDiskWrites()
        return mergedConfig()
    }

    // MARK: - Privacy Space One-Click Import Outer Settings

    @discardableResult
    public func importOuterSettingsIntoPrivacySpace(
        scope: PrivacyOuterImportScope
    ) throws -> PrivacyOuterImportResult {
        lock.lock()
        defer { lock.unlock() }

        func copyPublicDanmuToPrivateLocked() throws {
            var copied = danmuSettingsCache
            let pubSecret = cachedKeychainString(forAccount: Self.accountDanmuAppSecret) ?? copied.appSecret
            copied.appSecret = pubSecret
            privateDanmuSettingsCache = copied
            var sanitized = copied
            sanitized.appSecret = ""
            writeCodableAtomically(sanitized, to: file("private_danmu_settings.json"))
            if pubSecret.isEmpty {
                try? deleteCachedKeychain(forAccount: Self.accountPrivateDanmuAppSecret)
            } else {
                try setCachedKeychainString(pubSecret, forAccount: Self.accountPrivateDanmuAppSecret)
            }
        }

        func copyPublicSpiderGatewayToPrivateLocked() throws {
            var copied = spiderGatewayCache
            let pubToken = cachedKeychainString(forAccount: Self.accountSpiderGatewaySecret) ?? copied.token
            copied.token = pubToken
            privateSpiderGatewayCache = copied
            var sanitized = copied
            sanitized.token = ""
            writeCodableAtomically(sanitized, to: file("private_spider_gateway.json"))
            if pubToken.isEmpty {
                try? deleteCachedKeychain(forAccount: Self.accountPrivateSpiderGatewaySecret)
            } else {
                try setCachedKeychainString(pubToken, forAccount: Self.accountPrivateSpiderGatewaySecret)
            }
        }

        func copyPublicTmdbKeyToPrivateLocked() throws -> Bool {
            let pubKey = publicTmdbApiKey()
            guard !pubKey.isEmpty else { return false }
            try setCachedKeychainString(pubKey, forAccount: Self.privateTmdbApiKeyAccount)
            return true
        }

        func copyPublicNetdiskCredentialsToPrivateLocked() throws -> Int {
            var copiedCount = 0
            for provider in NetdiskProvider.allCases {
                let cred = publicNetdiskCredential(for: provider.rawValue)
                guard !cred.isEmpty else { continue }
                let privAccount = Self.privateNetdiskKeychainAccount(for: provider.rawValue)
                try setCachedKeychainString(cred, forAccount: privAccount)
                copiedCount += 1
            }
            return copiedCount
        }

        var copiedNetdiskCount = 0
        var copiedTmdbKey = false
        var clonedSubscriptionCount = 0
        var clonedLiveCount = 0
        var clonedMediaLibraryCount = 0

        switch scope {
        case .allSettingsOnly, .allSettingsAndCloneSources:
            let preservedSelected = privatePreferencesCache.selectedSiteKey
            let preservedPreferred = privatePreferencesCache.preferredSiteKey
            var copiedPrefs = preferencesCache
            copiedPrefs.selectedSiteKey = preservedSelected
            copiedPrefs.preferredSiteKey = preservedPreferred
            privatePreferencesCache = copiedPrefs
            writeCodableAtomically(privatePreferencesCache, to: file("private_preferences.json"))

            try copyPublicDanmuToPrivateLocked()
            try copyPublicSpiderGatewayToPrivateLocked()
            copiedTmdbKey = try copyPublicTmdbKeyToPrivateLocked()
            copiedNetdiskCount = try copyPublicNetdiskCredentialsToPrivateLocked()

            if scope == .allSettingsAndCloneSources {
                let enabledPublicSubs = subscriptionsCache.filter { !$0.isEffectivelyPrivate && $0.enabled }
                for sub in enabledPublicSubs {
                    let origId: String = {
                        let trimmed = sub.id.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { return trimmed }
                        let seed = !sub.warehouseUrl.isEmpty ? sub.warehouseUrl : (!sub.url.isEmpty ? sub.url : sub.rawContent)
                        let digest = SHA256.hash(data: Data(seed.utf8)).map { String(format: "%02x", $0) }.joined()
                        return String(digest.prefix(12))
                    }()
                    let cloneId = "priv_clone_\(origId)"
                    let cloneGroup = sub.group.contains("隐私") ? sub.group : "隐私 · \(sub.group)"
                    let clonedDepots = sub.depots.map { d in
                        CmsDepot(
                            name: d.name,
                            url: d.url,
                            subscriptionId: cloneId,
                            isPrivate: true
                        )
                    }
                    var cloned = sub
                    cloned.id = cloneId
                    cloned.group = cloneGroup
                    cloned.isPrivate = true
                    cloned.enabled = true
                    cloned.depots = clonedDepots
                    if let idx = subscriptionsCache.firstIndex(where: { $0.id == cloneId }) {
                        subscriptionsCache[idx] = cloned
                    } else {
                        subscriptionsCache.append(cloned)
                    }
                    clonedSubscriptionCount += 1
                }
                if clonedSubscriptionCount > 0 {
                    writeCodableAtomically(subscriptionsCache, to: file("subscriptions.json"))
                }

                let enabledPublicLives = standaloneLivesCache.filter { !$0.isPrivate && $0.enabled }
                for live in enabledPublicLives {
                    let cloneId = "priv_clone_\(live.id)"
                    var cloned = live
                    cloned.id = cloneId
                    cloned.isPrivate = true
                    cloned.enabled = true
                    if let idx = standaloneLivesCache.firstIndex(where: { $0.id == cloneId }) {
                        standaloneLivesCache[idx] = cloned
                    } else {
                        standaloneLivesCache.append(cloned)
                    }
                    clonedLiveCount += 1
                }
                if clonedLiveCount > 0 {
                    writeCodableAtomically(standaloneLivesCache, to: file("standalone_lives.json"))
                }

                let publicEmbyAccounts = embyAccountsCache.filter { !$0.isPrivate }
                var clonedEmbyCount = 0
                for acc in publicEmbyAccounts {
                    let cloneKey = "priv_clone_\(acc.key)"
                    var cloned = acc
                    cloned.key = cloneKey
                    cloned.isPrivate = true
                    cloned.allowCloudSync = false
                    if let idx = embyAccountsCache.firstIndex(where: { $0.key == cloneKey }) {
                        embyAccountsCache[idx] = cloned
                    } else {
                        embyAccountsCache.append(cloned)
                    }
                    if let token = embyAccessToken(forAccountId: acc.key), !token.isEmpty {
                        try setCachedKeychainString(token, forAccount: "emby_token_\(cloneKey)")
                    } else if !acc.accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        try setCachedKeychainString(acc.accessToken, forAccount: "emby_token_\(cloneKey)")
                    }
                    clonedEmbyCount += 1
                }
                if clonedEmbyCount > 0 {
                    writeCodableAtomically(embyAccountsCache, to: file("emby_accounts.json"))
                }

                let publicMediaAccounts = mediaLibraryAccountsCache.filter { !$0.isPrivate }
                var clonedOtherMediaCount = 0
                for acc in publicMediaAccounts {
                    let cloneKey = "priv_clone_\(acc.key)"
                    var cloned = acc
                    cloned.key = cloneKey
                    cloned.isPrivate = true
                    cloned.allowCloudSync = false
                    if let idx = mediaLibraryAccountsCache.firstIndex(where: {
                        $0.kind == cloned.kind && $0.key == cloneKey
                    }) {
                        mediaLibraryAccountsCache[idx] = cloned
                    } else {
                        mediaLibraryAccountsCache.append(cloned)
                    }
                    if let webdavPass = cachedKeychainString(forAccount: Self.webDavPasswordKeychainAccount(forAccountId: acc.key)),
                       !webdavPass.isEmpty
                    {
                        try setCachedKeychainString(
                            webdavPass,
                            forAccount: Self.webDavPasswordKeychainAccount(forAccountId: cloneKey)
                        )
                    }
                    if let smbPass = cachedKeychainString(forAccount: Self.smbPasswordKeychainAccount(forAccountId: acc.key)),
                       !smbPass.isEmpty
                    {
                        try setCachedKeychainString(
                            smbPass,
                            forAccount: Self.smbPasswordKeychainAccount(forAccountId: cloneKey)
                        )
                    }
                    if let genericSecret = cachedKeychainString(forAccount: acc.secretKeychainKey),
                       !genericSecret.isEmpty
                    {
                        try setCachedKeychainString(genericSecret, forAccount: cloned.secretKeychainKey)
                    }
                    clonedOtherMediaCount += 1
                }
                if clonedOtherMediaCount > 0 {
                    writeCodableAtomically(mediaLibraryAccountsCache, to: file("media_library_accounts.json"))
                }
                clonedMediaLibraryCount = clonedEmbyCount + clonedOtherMediaCount

                pruneParsedSubscriptionCacheLocked()
                syncMetadataTrackersLocked()
                persistPrivacyMetaLocked()
            }
            bumpConfigVersionLocked()

        case .appearanceAndHomeOnly:
            var next = privatePreferencesCache
            next.appThemeMode = preferencesCache.appThemeMode
            next.ambientGlowEnabled = preferencesCache.ambientGlowEnabled
            next.ambientTheme = preferencesCache.ambientTheme
            next.ambientIntensity = preferencesCache.ambientIntensity
            next.ambientPosterSync = preferencesCache.ambientPosterSync
            next.gridDensity = preferencesCache.gridDensity
            next.cardSubtitleMode = preferencesCache.cardSubtitleMode
            next.showHeroBanner = preferencesCache.showHeroBanner
            next.showContinueWatching = preferencesCache.showContinueWatching
            next.showCuratedDiscovery = preferencesCache.showCuratedDiscovery
            next.showMountedLibraries = preferencesCache.showMountedLibraries
            next.homeSectionOrder = preferencesCache.homeSectionOrder
            next.homeSectionHidden = preferencesCache.homeSectionHidden
            privatePreferencesCache = next
            writeCodableAtomically(privatePreferencesCache, to: file("private_preferences.json"))

        case .playbackDanmuAndNetdiskOnly:
            var next = privatePreferencesCache
            next.skipIntroSec = preferencesCache.skipIntroSec
            next.skipOutroSec = preferencesCache.skipOutroSec
            next.playSpeed = preferencesCache.playSpeed
            next.autoNext = preferencesCache.autoNext
            next.episodesDescending = preferencesCache.episodesDescending
            next.repeatMode = preferencesCache.repeatMode
            next.preferredLine = preferencesCache.preferredLine
            next.netdiskQuality = preferencesCache.netdiskQuality
            next.preferredQuality = preferencesCache.preferredQuality
            next.playerKernel = preferencesCache.playerKernel
            next.iosEngineMode = preferencesCache.iosEngineMode
            next.preferredDecoderTier = preferencesCache.preferredDecoderTier
            next.hdrToneMapping = preferencesCache.hdrToneMapping
            next.vocalLoudness = preferencesCache.vocalLoudness
            next.anime4kLightweight = preferencesCache.anime4kLightweight
            next.iosMpvLargeBuffer = preferencesCache.iosMpvLargeBuffer
            next.defaultAspectMode = preferencesCache.defaultAspectMode
            next.playerAlwaysShowClock = preferencesCache.playerAlwaysShowClock
            next.iosPlayerToolbarItems = preferencesCache.iosPlayerToolbarItems
            next.doubleTapLeftAction = preferencesCache.doubleTapLeftAction
            next.doubleTapCenterAction = preferencesCache.doubleTapCenterAction
            next.doubleTapRightAction = preferencesCache.doubleTapRightAction
            next.hlsAdStripEnabled = preferencesCache.hlsAdStripEnabled
            next.diskCacheMaxMb = preferencesCache.diskCacheMaxMb
            next.netdiskDriveOrder = preferencesCache.netdiskDriveOrder
            next.prioritizeLoggedInDrives = preferencesCache.prioritizeLoggedInDrives
            privatePreferencesCache = next
            writeCodableAtomically(privatePreferencesCache, to: file("private_preferences.json"))

            try copyPublicDanmuToPrivateLocked()
            copiedNetdiskCount = try copyPublicNetdiskCredentialsToPrivateLocked()
            bumpConfigVersionLocked()

        case .resetPrivacyDefaults:
            privatePreferencesCache = PlaybackPreferences()
            privateDanmuSettingsCache = DanmuSettings()
            privateSpiderGatewayCache = SpiderGatewayConfig()
            writeCodableAtomically(privatePreferencesCache, to: file("private_preferences.json"))
            writeCodableAtomically(privateDanmuSettingsCache, to: file("private_danmu_settings.json"))
            writeCodableAtomically(privateSpiderGatewayCache, to: file("private_spider_gateway.json"))
            try? deleteCachedKeychain(forAccount: Self.accountPrivateDanmuAppSecret)
            try? deleteCachedKeychain(forAccount: Self.accountPrivateSpiderGatewaySecret)
            try? deleteCachedKeychain(forAccount: Self.privateTmdbApiKeyAccount)
            for provider in NetdiskProvider.allCases {
                try? deleteCachedKeychain(forAccount: Self.privateNetdiskKeychainAccount(for: provider.rawValue))
            }
            bumpConfigVersionLocked()
        }

        return PrivacyOuterImportResult(
            scope: scope,
            copiedNetdiskCount: copiedNetdiskCount,
            copiedTmdbKey: copiedTmdbKey,
            clonedSubscriptionCount: clonedSubscriptionCount,
            clonedLiveCount: clonedLiveCount,
            clonedMediaLibraryCount: clonedMediaLibraryCount
        )
    }

    public func resetAllData() throws {
        lock.lock()
        defer { lock.unlock() }
        stateLock.lock()
        activeSpaceIsPrivate = false
        stateLock.unlock()

        let mediaAccountsToClear = mediaLibraryAccountsCache
        let embyAccountsToClear = embyAccountsCache
        let aiProfilesToClear = aiProfilesCache
        subscriptionsCache = []
        favoritesCache = []
        privateFavoritesCache = []
        historyCache = []
        privateHistoryCache = []
        searchHistoryCache = []
        privateSearchHistoryCache = []
        preferencesCache = PlaybackPreferences()
        privatePreferencesCache = PlaybackPreferences()
        userProfileCache = UserProfile()
        privateUserProfileCache = UserProfile()
        tombstonesCache = [:]
        videoSkipRecordsCache = [:]
        privateVideoSkipRecordsCache = [:]
        standaloneLivesCache = []
        siteOverridesCache = [:]
        privateSiteOverridesCache = [:]
        pickerSiteOrderCache = []
        privatePickerSiteOrderCache = []
        pickerRemovedSitesCache = []
        privatePickerRemovedSitesCache = []
        siteHealthResultsCache = [:]
        depotHealthResultsCache = [:]
        episodeScrapeOverridesCache = [:]
        seriesScrapeOverridesCache = [:]
        danmuSettingsCache = DanmuSettings()
        privateDanmuSettingsCache = DanmuSettings()
        danmuAuthHintsCache = []
        danmuSyncDocCache = DanmuSourceSyncDocument()
        danmuSyncBaseDocCache = nil
        aiConfigCache = AiConfig()
        aiProfilesCache = []
        aiUsageCache = AiUsageSummary()
        hasSavedAiUsageCache = false
        embyAccountsCache = []
        mediaLibraryAccountsCache = []
        personalCloudAccountsCache = []
        downloadTasksCache = []
        spiderGatewayCache = SpiderGatewayConfig()
        privateSpiderGatewayCache = SpiderGatewayConfig()
        knownPrivateSubscriptionIdsCache = []
        knownPrivateSiteKeysCache = []
        ambiguousLegacyRawKeysCache = []
        transitionedToPrivateSubIdsCache = []
        transitionedToPrivateSiteKeysCache = []
        parsedSubscriptionCache.removeAll()
        bumpConfigVersionLocked()

        // Cancel pending coalesced writes and wait for any in-flight write to complete before wiping disk.
        persistCoordinator.cancelPendingAndWaitSync()
        try? FileManager.default.removeItem(at: storageDirectory)
        try? FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)

        try? deleteCachedKeychain(forAccount: Self.accountWebDavSecret)
        try? deleteCachedKeychain(forAccount: Self.accountPrivacyPin)
        try? deleteCachedKeychain(forAccount: Self.accountSpiderGatewaySecret)
        try? deleteCachedKeychain(forAccount: Self.accountPrivateSpiderGatewaySecret)
        try? deleteCachedKeychain(forAccount: Self.accountAiApiKey)
        try? deleteCachedKeychain(forAccount: Self.accountAiOAuthSession)
        try? deleteCachedKeychain(forAccount: Self.accountAiLabToken)
        try? deleteCachedKeychain(forAccount: Self.accountDanmuAppSecret)
        try? deleteCachedKeychain(forAccount: Self.accountPrivateDanmuAppSecret)
        try? deleteCachedKeychain(forAccount: Self.tmdbApiKeyAccount)
        try? deleteCachedKeychain(forAccount: Self.privateTmdbApiKeyAccount)
        for acc in embyAccountsToClear {
            try? deleteCachedKeychain(forAccount: "emby_token_\(acc.key)")
        }
        for profile in aiProfilesToClear {
            try? deleteCachedKeychain(forAccount: profile.secretKeychainKey)
            try? deleteCachedKeychain(forAccount: profile.oauthTokenKeychainKey)
        }
        for acc in mediaAccountsToClear {
            try? deleteCachedKeychain(forAccount: acc.secretKeychainKey)
            try? deleteCachedKeychain(forAccount: Self.webDavPasswordKeychainAccount(forAccountId: acc.key))
            try? deleteCachedKeychain(forAccount: Self.smbPasswordKeychainAccount(forAccountId: acc.key))
        }
        for provider in NetdiskProvider.allCases {
            try? deleteCachedKeychain(forAccount: provider.keychainKey)
            try? deleteCachedKeychain(forAccount: "netdisk.\(provider.rawValue)")
            try? deleteCachedKeychain(forAccount: Self.privateNetdiskKeychainAccount(for: provider.rawValue))
        }

        keychainCacheLock.lock()
        keychainMemCache.removeAll()
        webDavConfigCache = nil
        webDavConfigLoaded = false
        keychainCacheLock.unlock()
    }

    private func siteKeysEquivalentLocked(_ a: String, _ b: String) -> Bool {
        if Self.siteKeysEquivalent(a, b) {
            return true
        }
        let cleanA = a.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanB = b.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanA.isEmpty, !cleanB.isEmpty else { return false }
        for sub in subscriptionsCache where !sub.id.isEmpty {
            let suffix = "_\(sub.id)"
            if cleanA.hasSuffix(suffix) {
                let rawA = String(cleanA.dropLast(suffix.count))
                if !rawA.isEmpty && (cleanB == rawA || cleanB == CmsSite.canonicalScopedKey(rawKey: rawA, subscriptionId: sub.id)) {
                    return true
                }
            }
            if cleanB.hasSuffix(suffix) {
                let rawB = String(cleanB.dropLast(suffix.count))
                if !rawB.isEmpty && (cleanA == rawB || cleanA == CmsSite.canonicalScopedKey(rawKey: rawB, subscriptionId: sub.id)) {
                    return true
                }
            }
        }
        return false
    }

    private func isKnownPrivateSiteKeyLocked(_ siteKey: String) -> Bool {
        let clean = siteKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        if knownPrivateSiteKeysCache.contains(clean) {
            return true
        }
        if let parsed = CmsSite.parseScopedKey(clean), knownPrivateSubscriptionIdsCache.contains(parsed.subscriptionId) {
            return true
        }
        for privSubId in knownPrivateSubscriptionIdsCache where !privSubId.isEmpty && clean.hasSuffix("_\(privSubId)") {
            return true
        }
        return false
    }

    private func isPrivateHistoryEntryLocked(_ item: WatchHistoryItem) -> Bool {
        let cleanSite = item.site.trimmingCharacters(in: .whitespacesAndNewlines)
        if isKnownPrivateSiteKeyLocked(cleanSite) {
            return true
        }
        let subId = item.subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subId.isEmpty && knownPrivateSubscriptionIdsCache.contains(subId) {
            return true
        }
        return false
    }

    private func buildVideoSkipCandidateSites(site: String, subscriptionId: String, rawSiteKey: String) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        func add(_ s: String) {
            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty, seen.insert(clean).inserted { out.append(clean) }
        }
        add(site)
        if let parsed = CmsSite.parseScopedKey(site) {
            add("\(parsed.rawKey)_\(parsed.subscriptionId)")
            add(parsed.rawKey)
        }
        if !subscriptionId.isEmpty && !rawSiteKey.isEmpty {
            add(CmsSite.canonicalScopedKey(rawKey: rawSiteKey, subscriptionId: subscriptionId))
            add("\(rawSiteKey)_\(subscriptionId)")
        }
        add(rawSiteKey)
        return out
    }

    private func lookupVideoSkipLocked(
        in store: [String: VideoSkipRecord],
        siteKey: String,
        videoId: String,
        exactKey: String
    ) -> VideoSkipRecord? {
        if let direct = store[exactKey] {
            return direct
        }
        var best: VideoSkipRecord?
        for (storedKey, rec) in store {
            let parts = storedKey.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, String(parts[1]) == videoId else { continue }
            if siteKeysEquivalentLocked(String(parts[0]), siteKey) {
                if best == nil || rec.updated > best!.updated {
                    best = rec
                }
            }
        }
        return best
    }

    // MARK: - Subscription Parse Cache, Config Versioning & Private Identity Trackers

    private static func subscriptionCacheKey(for sub: SubscriptionEntry) -> String {
        if !sub.id.isEmpty { return sub.id }
        return "anon|\(sub.url)|\(sub.name)"
    }

    private static func subscriptionEffectiveOrigin(for sub: SubscriptionEntry) -> String {
        let cleanDepot = sub.activeDepotUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        return !cleanDepot.isEmpty ? cleanDepot : sub.url
    }

    private static func subscriptionParseFingerprint(for sub: SubscriptionEntry, origin: String) -> String {
        let rawUtf8 = sub.rawContent.utf8
        var hash1: UInt64 = 0xcbf29ce484222325
        var hash2: UInt64 = 0x84222325cbf29ce4
        for byte in rawUtf8 {
            hash1 ^= UInt64(byte)
            hash1 &*= 0x100000001b3
            hash2 = (hash2 &* 131) &+ UInt64(byte)
        }
        let privFlag = sub.isEffectivelyPrivate ? "1" : "0"
        return "\(rawUtf8.count)|\(hash1)|\(hash2)|\(origin)|\(sub.group)|\(privFlag)|\(sub.id)|\(sub.name)"
    }

    private func cachedParsedSubscriptionLocked(_ sub: SubscriptionEntry, allowStore: Bool = true) -> CmsConfig? {
        guard !sub.rawContent.isEmpty else { return nil }
        let origin = Self.subscriptionEffectiveOrigin(for: sub)
        let cacheKey = Self.subscriptionCacheKey(for: sub)
        let fp = Self.subscriptionParseFingerprint(for: sub, origin: origin)
        if let hit = parsedSubscriptionCache[cacheKey], hit.fingerprint == fp {
            return hit.parsed
        }
        guard let parsed = try? CmsParser.parseConfig(
            sub.rawContent,
            origin: origin,
            defaultGroup: sub.group,
            isPrivate: sub.isEffectivelyPrivate,
            subscriptionId: sub.id,
            defaultName: sub.name
        ) else {
            return nil
        }
        if allowStore {
            parsedSubscriptionCache[cacheKey] = (fp, parsed)
        }
        return parsed
    }

    private func pruneParsedSubscriptionCacheLocked() {
        let activeKeys = Set(subscriptionsCache.map { Self.subscriptionCacheKey(for: $0) })
        parsedSubscriptionCache = parsedSubscriptionCache.filter { activeKeys.contains($0.key) }
    }

    private func bumpConfigVersionLocked() {
        configVersion &+= 1
        mergedConfigCache = nil
    }

    private func bumpConfigVersion() {
        lock.lock()
        configVersion &+= 1
        mergedConfigCache = nil
        lock.unlock()
    }

    private func syncMetadataTrackersLocked(additionalSubs: [SubscriptionEntry] = []) {
        var rawOwnersByKey: [String: Set<String>] = [:]
        var activePublicRawKeys = Set<String>()
        var activePrivateRawKeys = Set<String>()
        var activePublicSubIds = Set<String>()
        var previousPublicSiteKeys = Set<String>()
        var currentParsedSitesBySubId: [String: (isPrivate: Bool, sites: [(rawKey: String, canonicalKey: String, isPrivate: Bool)])] = [:]

        func inspectSub(_ sub: SubscriptionEntry, isCurrent: Bool) {
            let subPriv = sub.isEffectivelyPrivate
            if !sub.id.isEmpty {
                if subPriv {
                    knownPrivateSubscriptionIdsCache.insert(sub.id)
                } else if isCurrent {
                    activePublicSubIds.insert(sub.id)
                }
            }
            guard let cfg = cachedParsedSubscriptionLocked(sub, allowStore: isCurrent) else {
                return
            }
            var intraCounts: [String: Int] = [:]
            var entries: [(rawKey: String, canonicalKey: String, isPrivate: Bool)] = []
            entries.reserveCapacity(cfg.sites.count)
            for site in cfg.sites {
                let raw = site.rawKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? site.key : site.rawKey
                let occ = intraCounts[raw, default: 0]
                intraCounts[raw] = occ + 1
                let disambig = occ == 0 ? raw : "\(raw)#\(occ + 1)"
                let canonical = CmsSite.canonicalScopedKey(rawKey: disambig, subscriptionId: sub.id)
                let ownerTag = sub.id.isEmpty ? sub.url : sub.id
                let sitePriv = subPriv || site.isEffectivelyPrivate
                rawOwnersByKey[raw, default: []].insert(ownerTag)
                if sitePriv {
                    activePrivateRawKeys.insert(raw)
                    knownPrivateSiteKeysCache.insert(canonical)
                    if !sub.id.isEmpty {
                        knownPrivateSiteKeysCache.insert("\(raw)_\(sub.id)")
                    }
                } else if isCurrent {
                    activePublicRawKeys.insert(raw)
                } else {
                    previousPublicSiteKeys.insert(canonical)
                }
                entries.append((raw, canonical, sitePriv))
            }
            if isCurrent {
                currentParsedSitesBySubId[sub.id] = (subPriv, entries)
            }
        }

        for prevSub in additionalSubs { inspectSub(prevSub, isCurrent: false) }
        for curSub in subscriptionsCache { inspectSub(curSub, isCurrent: true) }

        for acc in embyAccountsCache where acc.isPrivate {
            let trimmedKey = acc.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty else { continue }
            knownPrivateSiteKeysCache.insert("emby_\(trimmedKey)")
            knownPrivateSiteKeysCache.insert("\(ExternalMediaLibraryDispatcher.embyPrefix)\(trimmedKey)")
        }
        for acc in mediaLibraryAccountsCache where acc.isPrivate {
            let trimmedKey = acc.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty else { continue }
            let prefix = Self.externalLibraryPrefix(for: acc.kind)
            knownPrivateSiteKeysCache.insert("\(acc.kind.rawValue)_\(trimmedKey)")
            knownPrivateSiteKeysCache.insert("\(prefix)\(trimmedKey)")
        }

        for curKey in previousPublicSiteKeys where knownPrivateSiteKeysCache.contains(curKey) {
            transitionedToPrivateSiteKeysCache.insert(curKey)
        }
        for (rawKey, ownerIds) in rawOwnersByKey where ownerIds.count > 1 {
            ambiguousLegacyRawKeysCache.insert(rawKey)
        }
        for raw in activePrivateRawKeys where !activePublicRawKeys.contains(raw) {
            knownPrivateSiteKeysCache.insert(raw)
        }
        for pubSubId in activePublicSubIds {
            knownPrivateSubscriptionIdsCache.remove(pubSubId)
            transitionedToPrivateSubIdsCache.remove(pubSubId)
            if let info = currentParsedSitesBySubId[pubSubId], !info.isPrivate {
                for entry in info.sites where !entry.isPrivate {
                    knownPrivateSiteKeysCache.remove(entry.canonicalKey)
                    knownPrivateSiteKeysCache.remove("\(entry.rawKey)_\(pubSubId)")
                    transitionedToPrivateSiteKeysCache.remove(entry.canonicalKey)
                    if !activePrivateRawKeys.contains(entry.rawKey) {
                        knownPrivateSiteKeysCache.remove(entry.rawKey)
                    }
                }
            }
        }
    }

    private func isUnambiguousLegacyRawKeyLocked(_ rawKey: String, forSubscriptionId subId: String) -> Bool {
        let clean = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              !ambiguousLegacyRawKeysCache.contains(clean),
              !knownPrivateSiteKeysCache.contains(clean)
        else {
            return false
        }
        var matchingSubIds = Set<String>()
        for sub in subscriptionsCache where !sub.rawContent.isEmpty {
            guard let cfg = cachedParsedSubscriptionLocked(sub) else { continue }
            if cfg.sites.contains(where: {
                let raw = $0.rawKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? $0.key : $0.rawKey
                return raw == clean
            }) {
                matchingSubIds.insert(sub.id)
            }
        }
        return matchingSubIds == [subId]
    }

    private func persistPrivacyMetaLocked() {
        let meta = PrivacyAndIdentityMetadata(
            knownPrivateSubscriptionIds: Array(knownPrivateSubscriptionIdsCache).sorted(),
            knownPrivateSiteKeys: Array(knownPrivateSiteKeysCache).sorted(),
            ambiguousLegacyRawKeys: Array(ambiguousLegacyRawKeysCache).sorted(),
            transitionedToPrivateSubIds: Array(transitionedToPrivateSubIdsCache).sorted(),
            transitionedToPrivateSiteKeys: Array(transitionedToPrivateSiteKeysCache).sorted()
        )
        writeCodableAtomically(meta, to: file("privacy_meta.json"))
    }

    private func persistAllFilesLocked() {
        writeCodableAtomically(subscriptionsCache, to: file("subscriptions.json"))
        writeCodableAtomically(favoritesCache, to: file("favorites.json"))
        writeCodableAtomically(privateFavoritesCache, to: file("private_favorites.json"))
        writeCodableAtomically(historyCache, to: file("history.json"))
        writeCodableAtomically(preferencesCache, to: file("preferences.json"))
        writeCodableAtomically(tombstonesCache, to: file("tombstones.json"))
        writeCodableAtomically(searchHistoryCache, to: file("search_history.json"))
        writeCodableAtomically(embyAccountsCache, to: file("emby_accounts.json"))
        persistPrivacyMetaLocked()
    }

    private func recordTombstoneLocked(key: String, timestampMs: Int64) {
        guard !key.isEmpty, timestampMs > 0 else { return }
        tombstonesCache[key] = timestampMs
        boundTombstonesLocked()
        writeCodableAtomically(tombstonesCache, to: file("tombstones.json"))
    }

    private func boundTombstonesLocked() {
        guard tombstonesCache.count > Self.maxSyncTombstones else { return }
        let sorted = tombstonesCache.sorted { $0.value > $1.value }.prefix(Self.maxSyncTombstones)
        tombstonesCache = Dictionary(uniqueKeysWithValues: sorted.map { ($0.key, $0.value) })
    }

    private func file(_ name: String) -> URL {
        storageDirectory.appendingPathComponent(name)
    }

    private func readCodable<T: Decodable>(from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func writeCodableAtomically<T: Encodable & Sendable>(_ value: T, to url: URL) {
        let snapshot = value
        persistCoordinator.enqueueWrite(url: url) {
            try? JSONEncoder().encode(snapshot)
        }
    }

    private func scheduleFileRemoval(at url: URL) {
        persistCoordinator.enqueueRemove(url: url)
    }
}
