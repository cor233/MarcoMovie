// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

/// Zero-loss idempotent migrator that seamlessly imports existing Flutter iOS (`v0.8.7` and earlier)
/// user data on first launch of the pure-Swift native app without ever deleting legacy files or keys.
///
/// Sources imported:
/// 1. `UserDefaults` (`flutter.*` SharedPreferences keys)
/// 2. `Application Support/` files (`subscriptions.json`, `watch_history.json`, `marco_downloads.json`, `secure_credentials.enc`)
/// 3. `flutter_secure_storage_service` Keychain items (WebDAV password, 5 netdisks, AI secrets, Danmu secret, Spider Gateway token)
public enum LegacyFlutterMigrator {
    public static let migrationFlagKey = "marco_ios_native_migrated_v1"
    public static let legacyFlutterKeychainService = "flutter_secure_storage_service"
    private static let legacyEncPrefix = "mm_sec_v1"

    private static let secretKeysToProbe: [String] = [
        "webdav_pass",
        "netdisk_quark_cookie",
        "netdisk_uc_cookie",
        "netdisk_baidu_cookie",
        "netdisk_ali_token",
        "netdisk_115_cookie",
        "spider_gateway_token",
        "marco_ai_api_key_v1",
        "marco_ai_oauth_session_v1",
        "marco_ai_lab_token_v1",
        "danmu_app_secret",
    ]

    /// Decrypts a legacy Flutter `secure_credentials.enc` payload (`mm_sec_v1:<salt>:<iv>:<tag>:<cipher>`).
    /// Matches Dart `DefaultSecureCredentialStore._decryptLegacyEntries` byte-for-byte.
    public static func decryptLegacySecureCredentialsFile(
        _ rawData: Data,
        hostCandidates: [String]? = nil
    ) -> [String: String]? {
        guard !rawData.isEmpty,
              let payload = String(data: rawData, encoding: .utf8)
        else {
            return nil
        }
        let parts = payload.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ":")
        guard parts.count == 5, parts[0] == legacyEncPrefix,
              let salt = hexDecode(parts[1]),
              let iv = hexDecode(parts[2]),
              let tag = hexDecode(parts[3]),
              let cipher = hexDecode(parts[4]),
              !salt.isEmpty, !iv.isEmpty, tag.count == 32
        else {
            return nil
        }

        let candidates: [String] = hostCandidates ?? [
            "mobile_marco_credential_key",
            ProcessInfo.processInfo.hostName,
            "desktop_marco_credential_key",
        ]

        for host in candidates where !host.isEmpty {
            let seed = Data("marco_movie_secure_storage_seed:\(host)".utf8)
            let derivedKey = Data(HMAC<SHA256>.authenticationCode(for: salt, using: SymmetricKey(data: seed)))

            var macInput = Data()
            macInput.reserveCapacity(salt.count + iv.count + cipher.count)
            macInput.append(salt)
            macInput.append(iv)
            macInput.append(cipher)
            let expectedTag = Data(HMAC<SHA256>.authenticationCode(for: macInput, using: SymmetricKey(data: derivedKey)))
            guard constantTimeEquals(tag, expectedTag) else { continue }

            let keystream = deriveLegacyKeystream(key: derivedKey, iv: iv, length: cipher.count)
            var plain = Data(count: cipher.count)
            for i in 0..<cipher.count {
                plain[i] = cipher[i] ^ keystream[i]
            }
            guard let jsonObj = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any] else {
                continue
            }
            var out: [String: String] = [:]
            for (k, v) in jsonObj where !(v is NSNull) {
                out[k] = String(describing: v)
            }
            return out
        }
        return nil
    }

    /// Encrypts entries using the exact legacy `mm_sec_v1:` wire format (used in round-trip migration unit tests).
    public static func encryptLegacySecureCredentialsForTesting(
        _ entries: [String: String],
        host: String = "mobile_marco_credential_key"
    ) throws -> Data {
        let plainData = try JSONSerialization.data(withJSONObject: entries, options: [.sortedKeys])
        var saltBytes = [UInt8](repeating: 0, count: 16)
        var ivBytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 {
            saltBytes[i] = UInt8.random(in: 0...255)
            ivBytes[i] = UInt8.random(in: 0...255)
        }
        let salt = Data(saltBytes)
        let iv = Data(ivBytes)
        let seed = Data("marco_movie_secure_storage_seed:\(host)".utf8)
        let key = Data(HMAC<SHA256>.authenticationCode(for: salt, using: SymmetricKey(data: seed)))
        let ks = deriveLegacyKeystream(key: key, iv: iv, length: plainData.count)
        var cipher = Data(count: plainData.count)
        for i in 0..<plainData.count {
            cipher[i] = plainData[i] ^ ks[i]
        }
        var macInput = Data()
        macInput.append(salt)
        macInput.append(iv)
        macInput.append(cipher)
        let tag = Data(HMAC<SHA256>.authenticationCode(for: macInput, using: SymmetricKey(data: key)))

        func toHex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
        let line = "\(legacyEncPrefix):\(toHex(salt)):\(toHex(iv)):\(toHex(tag)):\(toHex(cipher))"
        return Data(line.utf8)
    }

    /// Executes one-time non-destructive migration into `storage`.
    @discardableResult
    public static func migrateIfNeeded(
        into storage: IOSStorageManager,
        defaults: UserDefaults = .standard,
        legacyApplicationSupportDir: URL? = nil,
        legacyDocumentsDir: URL? = nil,
        legacyKeychain: KeychainStoreProtocol? = nil,
        force: Bool = false
    ) -> LegacyMigrationReport {
        if !force && defaults.bool(forKey: migrationFlagKey) {
            return LegacyMigrationReport(performed: false, alreadyCompleted: true)
        }

        let appSupportDir = legacyApplicationSupportDir
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let documentsDir = legacyDocumentsDir
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? appSupportDir
        let flutterKeychain = legacyKeychain ?? SystemKeychainStore(service: legacyFlutterKeychainService)

        var report = LegacyMigrationReport(performed: true, alreadyCompleted: false)

        func fStr(_ key: String) -> String? {
            if let s = defaults.string(forKey: "flutter.\(key)") { return s }
            return nil
        }
        func fBool(_ key: String) -> Bool? {
            let full = "flutter.\(key)"
            guard defaults.object(forKey: full) != nil else { return nil }
            return defaults.bool(forKey: full)
        }
        func fInt(_ key: String) -> Int? {
            let full = "flutter.\(key)"
            guard let obj = defaults.object(forKey: full) else { return nil }
            if let n = obj as? NSNumber { return n.intValue }
            if let s = obj as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return nil
        }
        func fInt64(_ key: String) -> Int64? {
            let full = "flutter.\(key)"
            guard let obj = defaults.object(forKey: full) else { return nil }
            if let n = obj as? NSNumber { return n.int64Value }
            if let s = obj as? String { return Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return nil
        }
        func fDouble(_ key: String) -> Double? {
            let full = "flutter.\(key)"
            guard let obj = defaults.object(forKey: full) else { return nil }
            if let n = obj as? NSNumber { return n.doubleValue }
            if let s = obj as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return nil
        }
        func fStringList(_ key: String) -> [String]? {
            let full = "flutter.\(key)"
            if let arr = defaults.stringArray(forKey: full) { return arr }
            if let raw = defaults.string(forKey: full),
               let parsed = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [Any]
            {
                return parsed.compactMap { item in
                    if let s = item as? String { return s }
                    if let n = item as? NSNumber { return n.stringValue }
                    return nil
                }
            }
            return nil
        }
        func candidateDataFiles(_ name: String) -> [URL] {
            let dataDir = appSupportDir.appendingPathComponent("data", isDirectory: true)
            return [
                dataDir.appendingPathComponent(name),
                dataDir.appendingPathComponent("\(name).bak"),
                appSupportDir.appendingPathComponent(name),
                appSupportDir.appendingPathComponent("\(name).bak"),
            ]
        }
        func cleanDictStr(_ dict: [String: Any], keys: [String]) -> String {
            for k in keys {
                guard let raw = dict[k], !(raw is NSNull) else { continue }
                if let s = raw as? String {
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                } else if let n = raw as? NSNumber {
                    return n.stringValue
                }
            }
            return ""
        }
        func cleanDictBool(_ dict: [String: Any], key: String, fallback: Bool) -> Bool {
            guard let raw = dict[key], !(raw is NSNull) else { return fallback }
            if let b = raw as? Bool { return b }
            if let n = raw as? NSNumber { return n.intValue != 0 }
            if let s = raw as? String {
                let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ["1", "true", "yes"].contains(lower) { return true }
                if ["0", "false", "no"].contains(lower) { return false }
            }
            return fallback
        }

        // 1. Decrypt legacy secure_credentials.enc (checking /data first + .bak fallback)
        //    + read flutter_secure_storage Keychain
        var legacySecrets: [String: String] = [:]
        var sawEncFile = false
        var decryptedEncFile = false
        for encFile in candidateDataFiles("secure_credentials.enc") {
            guard FileManager.default.fileExists(atPath: encFile.path) else { continue }
            sawEncFile = true
            guard let encData = try? Data(contentsOf: encFile), !encData.isEmpty else { continue }
            if let decrypted = decryptLegacySecureCredentialsFile(encData) {
                for (k, v) in decrypted where !v.isEmpty {
                    legacySecrets[k] = v
                }
                decryptedEncFile = true
                break
            }
        }
        if sawEncFile && !decryptedEncFile {
            report.warnings.append("legacy_secure_credentials_decrypt_failed")
        }
        for key in secretKeysToProbe {
            if let data = try? flutterKeychain.data(forAccount: key),
               let val = String(data: data, encoding: .utf8),
               !val.isEmpty
            {
                legacySecrets[key] = val
            } else if let fallback = fStr(key), !fallback.isEmpty, legacySecrets[key] == nil {
                legacySecrets[key] = fallback
            }
        }

        // 2. Subscriptions: prefer Application Support/data/subscriptions.json (+ .bak + root fallback),
        //    then flutter.saved_subscriptions / flutter.config_raw_json
        var migratedSubs: [SubscriptionEntry] = []
        var loadedSubsFromDisk = false
        for subsFile in candidateDataFiles("subscriptions.json") {
            guard FileManager.default.fileExists(atPath: subsFile.path),
                  let data = try? Data(contentsOf: subsFile),
                  !data.isEmpty,
                  let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
            else { continue }
            migratedSubs = arr.map { SubscriptionEntry.fromDictionary($0) }
            loadedSubsFromDisk = true
            break
        }
        if !loadedSubsFromDisk {
            if let rawSubsStr = fStr("saved_subscriptions"),
               let arr = (try? JSONSerialization.jsonObject(with: Data(rawSubsStr.utf8))) as? [[String: Any]]
            {
                migratedSubs = arr.map { SubscriptionEntry.fromDictionary($0) }
            } else if let rawConfig = fStr("config_raw_json"), !rawConfig.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let origin = fStr("origin") ?? ""
                let activeDepot = fStr("active_depot_name") ?? ""
                var depots: [CmsDepot] = []
                if let rawDepots = fStr("saved_depots"),
                   let dArr = (try? JSONSerialization.jsonObject(with: Data(rawDepots.utf8))) as? [[String: Any]]
                {
                    depots = dArr.map {
                        CmsDepot(
                            name: ($0["name"] as? String) ?? "",
                            url: ($0["url"] as? String) ?? "",
                            subscriptionId: ($0["subscriptionId"] as? String) ?? "migrated_primary"
                        )
                    }
                }
                if let parsed = try? CmsParser.parseConfig(rawConfig, origin: origin) {
                    migratedSubs = [
                        SubscriptionEntry(
                            id: "migrated_primary",
                            name: activeDepot.isEmpty ? "已迁移的订阅" : activeDepot,
                            url: origin,
                            rawContent: rawConfig,
                            siteCount: parsed.sites.count,
                            liveCount: parsed.lives.count,
                            updatedAt: Int64(Date().timeIntervalSince1970 * 1000),
                            activeDepotName: activeDepot,
                            depots: depots.isEmpty ? parsed.depots : depots
                        ),
                    ]
                }
            }
        }
        if !migratedSubs.isEmpty && storage.subscriptions().isEmpty {
            storage.saveSubscriptions(migratedSubs)
            report.subscriptionsMigrated = migratedSubs.count
        }

        // 3. Watch History: respect `flutter.watch_history_prefs_pending_flush == true` priority;
        //    otherwise prefer Application Support/data/watch_history.json (+ .bak + root fallback).
        func readDiskWatchHistory() -> [WatchHistoryItem]? {
            for histFile in candidateDataFiles("watch_history.json") {
                guard FileManager.default.fileExists(atPath: histFile.path),
                      let data = try? Data(contentsOf: histFile),
                      !data.isEmpty,
                      let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
                else { continue }
                return arr.map { WatchHistoryItem.fromDictionary($0) }
            }
            return nil
        }
        func readPrefsWatchHistory() -> [WatchHistoryItem]? {
            guard let rawHist = fStr("watch_history"),
                  !rawHist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let arr = (try? JSONSerialization.jsonObject(with: Data(rawHist.utf8))) as? [[String: Any]]
            else { return nil }
            return arr.map { WatchHistoryItem.fromDictionary($0) }
        }

        let preferPrefsHistory = fBool("watch_history_prefs_pending_flush") == true
        let migratedHist: [WatchHistoryItem]
        if preferPrefsHistory {
            migratedHist = readPrefsWatchHistory() ?? readDiskWatchHistory() ?? []
        } else {
            migratedHist = readDiskWatchHistory() ?? readPrefsWatchHistory() ?? []
        }
        if !migratedHist.isEmpty && storage.watchHistory().isEmpty {
            storage.saveWatchHistoryRaw(migratedHist)
            report.watchHistoryMigrated = migratedHist.count
        }

        // 4. Public & Private Favorites
        if let rawFav = fStr("favorites"),
           let arr = (try? JSONSerialization.jsonObject(with: Data(rawFav.utf8))) as? [[String: Any]],
           storage.favorites().isEmpty
        {
            let favs = arr.map { FavoriteItem.fromDictionary($0) }
            storage.saveFavoritesRaw(favs)
            report.favoritesMigrated = favs.count
        }
        if let rawPrivFav = fStr("private_favorites"),
           let arr = (try? JSONSerialization.jsonObject(with: Data(rawPrivFav.utf8))) as? [[String: Any]],
           storage.privateFavorites().isEmpty
        {
            let privFavs = arr.map { FavoriteItem.fromDictionary($0) }
            storage.savePrivateFavorites(privFavs)
            report.privateFavoritesMigrated = privFavs.count
        }

        // 5. Search History (Public & Private)
        if let pubSearch = fStringList("global_search_history"), !pubSearch.isEmpty {
            storage.saveSearchHistory(pubSearch, isPrivateSpace: false)
        }
        if let privSearch = fStringList("private_search_history"), !privSearch.isEmpty {
            storage.saveSearchHistory(privSearch, isPrivateSpace: true)
        }

        // 6. Tombstones, Video Skip Records, Site Picker Overrides/Order/Removals & Scrape Overrides
        if let rawTombs = fStr("sync_tombstones"),
           let map = (try? JSONSerialization.jsonObject(with: Data(rawTombs.utf8))) as? [String: Any]
        {
            var tombs: [String: Int64] = storage.tombstones()
            for (k, v) in map {
                if let n = v as? NSNumber, n.int64Value > 0 {
                    tombs[k] = max(tombs[k] ?? 0, n.int64Value)
                }
            }
            storage.saveTombstones(tombs)
        }
        if let rawSkips = fStr("video_skip_records"),
           let map = (try? JSONSerialization.jsonObject(with: Data(rawSkips.utf8))) as? [String: Any]
        {
            for (k, v) in map {
                guard let entry = v as? [String: Any] else { continue }
                let intro = (entry["intro"] as? NSNumber)?.intValue ?? 0
                let outro = (entry["outro"] as? NSNumber)?.intValue ?? 0
                let updated = (entry["updated"] as? NSNumber)?.int64Value ?? 0
                storage.setVideoSkipRecord(VideoSkipRecord(intro: intro, outro: outro, updated: updated), for: k)
            }
        }
        if let rawOverrides = fStr("picker_site_overrides"),
           let map = (try? JSONSerialization.jsonObject(with: Data(rawOverrides.utf8))) as? [String: Any]
        {
            var overrides = storage.pickerSiteOverrides()
            for (k, v) in map {
                guard let dict = v as? [String: Any] else { continue }
                let ov = SiteOverride.fromDictionary(dict)
                if !ov.isEmpty {
                    overrides[k] = ov
                }
            }
            if !overrides.isEmpty {
                storage.savePickerSiteOverrides(overrides)
            }
        }
        if let siteOrder = fStringList("picker_site_order"), !siteOrder.isEmpty {
            storage.savePickerSiteOrder(siteOrder)
        }
        if let removedSites = fStringList("picker_removed_sites"), !removedSites.isEmpty {
            storage.savePickerRemovedSites(removedSites)
        }
        if let rawEpScrape = fStr("episode_scrape_overrides_v1"),
           let map = (try? JSONSerialization.jsonObject(with: Data(rawEpScrape.utf8))) as? [String: Any]
        {
            var epOverrides = storage.episodeScrapeOverrides()
            for (k, v) in map {
                guard let dict = v as? [String: Any] else { continue }
                let ov = EpisodeScrapeOverride.fromDictionary(dict)
                if !ov.isDefault {
                    epOverrides[k] = ov
                }
            }
            if !epOverrides.isEmpty {
                storage.saveEpisodeScrapeOverrides(epOverrides)
            }
        }
        if let rawSeriesScrape = fStr("series_scrape_overrides_v1"),
           let map = (try? JSONSerialization.jsonObject(with: Data(rawSeriesScrape.utf8))) as? [String: Any]
        {
            var seriesOverrides = storage.seriesScrapeOverrides()
            for (k, v) in map {
                guard let dict = v as? [String: Any] else { continue }
                let ov = SeriesScrapeOverride.fromDictionary(dict)
                if !ov.isEmpty {
                    seriesOverrides[k] = ov
                }
            }
            if !seriesOverrides.isEmpty {
                storage.saveSeriesScrapeOverrides(seriesOverrides)
            }
        }

        // 7. Standalone Live Sources
        if let rawLives = fStr("standalone_live_sources_v1"),
           let arr = (try? JSONSerialization.jsonObject(with: Data(rawLives.utf8))) as? [[String: Any]]
        {
            let lives = arr.compactMap { StandaloneLiveSource.fromDictionary($0) }
            if !lives.isEmpty {
                storage.saveStandaloneLiveSources(lives)
                report.standaloneLivesMigrated = lives.count
            }
        }

        // 8. Privacy PIN (preserve PBKDF2-SHA256 or legacy hash verbatim!)
        if let rawPin = fStr("privacy_password"), !rawPin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if !storage.hasPrivacyPin() {
                try? storage.setStoredPrivacyPinHashVerbatim(rawPin)
                report.privacyPinMigrated = true
            }
        }

        // 9. Preferences
        storage.updatePreferences { prefs in
            if let v = fInt("skip_intro_sec") { prefs.skipIntroSec = v }
            if let v = fInt("skip_outro_sec") { prefs.skipOutroSec = v }
            if let v = fDouble("play_speed") { prefs.playSpeed = v }
            if let v = fBool("auto_next") { prefs.autoNext = v }
            if let v = fBool("episodes_descending") { prefs.episodesDescending = v }
            if let v = fStr("repeat_mode"), !v.isEmpty { prefs.repeatMode = v }
            if let v = fStr("selected_site"), !v.isEmpty { prefs.selectedSiteKey = v }
            if let v = fStr("preferred_site"), !v.isEmpty { prefs.preferredSiteKey = v }
            if let v = fStr("preferred_line"), !v.isEmpty { prefs.preferredLine = v }
            if let v = fStr("preferred_quality"), !v.isEmpty { prefs.preferredQuality = v }
            if let v = fStr("player_kernel"), !v.isEmpty { prefs.playerKernel = v }
            if let v = fStr("ios_player_engine_mode") { prefs.iosEngineMode = IosPlaybackEngineMode.fromId(v) }
            if let v = fStr("ios_mpv_hdr_tone_mapping") { prefs.hdrToneMapping = IosHdrToneMappingMode.fromId(v) }
            if let v = fStr("vocal_loudness_preset") { prefs.vocalLoudness = VocalLoudnessPreset.fromId(v) }
            if let v = fBool("ios_anime4k_lightweight") { prefs.anime4kLightweight = v }
            if let v = fBool("ios_mpv_large_buffer") { prefs.iosMpvLargeBuffer = v }
            if let v = fStr("app_theme_mode") { prefs.appThemeMode = AppThemeMode.fromId(v) }
            if let v = fBool("ambient_glow_enabled") { prefs.ambientGlowEnabled = v }
            if let v = fStr("tv_ambient_theme"), !v.isEmpty { prefs.ambientTheme = v }
            if let v = fStr("tv_ambient_intensity"), !v.isEmpty { prefs.ambientIntensity = v }
            if let v = fBool("tv_ambient_poster_sync") { prefs.ambientPosterSync = v }
            if let v = fBool("hls_ad_strip_enabled") ?? fBool("hls_ad_removal_enabled") { prefs.hlsAdStripEnabled = v }
            if let v = fInt("disk_cache_max_mb") ?? fInt("media_disk_cache_limit_mb") { prefs.diskCacheMaxMb = v }
            if let v = fStr("default_aspect_mode"), !v.isEmpty { prefs.defaultAspectMode = v }
            if let v = fBool("player_always_show_clock") { prefs.playerAlwaysShowClock = v }
            if let v = fStr("grid_density"), !v.isEmpty { prefs.gridDensity = v }
            if let v = fStr("card_subtitle_mode"), !v.isEmpty { prefs.cardSubtitleMode = v }
            if let v = fBool("show_hero_banner") { prefs.showHeroBanner = v }
            if let v = fBool("show_continue_watching") { prefs.showContinueWatching = v }
            if let v = fBool("show_curated_discovery") { prefs.showCuratedDiscovery = v }
            if let v = fStringList("home_section_order"), !v.isEmpty { prefs.homeSectionOrder = v }
            if let v = fStringList("home_section_hidden") { prefs.homeSectionHidden = v }
            if let v = fStringList("ios_player_toolbar_items_v1"), !v.isEmpty { prefs.iosPlayerToolbarItems = v }
            if let v = fStringList("netdisk_drive_order"), !v.isEmpty { prefs.netdiskDriveOrder = v }
            if let v = fBool("netdisk_prioritize_logged_in") { prefs.prioritizeLoggedInDrives = v }
            if let v = fBool("live_auto_categorize_v1") { prefs.liveAutoCategorize = v }
            if let v = fBool("live_hide_unreachable_v1") { prefs.liveHideUnreachable = v }
        }

        // 10. Netdisk Credentials (all 5 providers)
        let netdiskMap: [(provider: NetdiskProvider, secretKey: String)] = [
            (.quark, "netdisk_quark_cookie"),
            (.uc, "netdisk_uc_cookie"),
            (.baidu, "netdisk_baidu_cookie"),
            (.ali, "netdisk_ali_token"),
            (.drive115, "netdisk_115_cookie"),
        ]
        for (provider, secretKey) in netdiskMap {
            if let val = legacySecrets[secretKey], !val.isEmpty {
                if (try? storage.setNetdiskCredential(val, for: provider.rawValue)) != nil {
                    report.credentialsMigrated += 1
                }
            }
        }

        // 11. WebDAV Config
        let webdavUrl = fStr("webdav_url") ?? ""
        if !webdavUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let webdavCfg = WebDavConfig(
                url: webdavUrl,
                username: fStr("webdav_user") ?? "",
                password: legacySecrets["webdav_pass"] ?? "",
                autoSync: fBool("webdav_auto") ?? true,
                syncSubscriptions: fBool("webdav_sync_subs") ?? true,
                syncHistory: fBool("webdav_sync_history") ?? true,
                syncDanmu: fBool("webdav_sync_danmu") ?? true,
                lastSyncTimeMs: fInt64("sync_last_time") ?? 0,
                lastSyncStatus: fStr("sync_last_status") ?? "",
                lastDanmuSyncStatus: fStr("sync_danmu_last_status") ?? ""
            )
            if (try? storage.saveWebDavConfig(webdavCfg)) != nil {
                report.credentialsMigrated += 1
            }
        }

        // 12. Spider Gateway
        if let gwUrl = fStr("spider_gateway_url"), !gwUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let gw = SpiderGatewayConfig(
                enabled: fBool("spider_gateway_enabled") ?? false,
                baseUrl: gwUrl,
                deviceName: fStr("spider_gateway_device_name") ?? "",
                token: legacySecrets["spider_gateway_token"] ?? ""
            )
            try? storage.saveSpiderGatewayConfig(gw)
        }

        // 13. Danmaku Settings, Auth Hints & 3-Way Sync Base (unconditionally migrate whenever any danmu key exists!)
        let allDefaultsDict = defaults.dictionaryRepresentation()
        let hasAnyLegacyDanmuKey = legacySecrets["danmu_app_secret"] != nil
            || allDefaultsDict.keys.contains(where: { $0.hasPrefix("flutter.danmu_") })
        if hasAnyLegacyDanmuKey {
            let existingDs = storage.danmuSettings()
            let danmuServerUrls = fStr("danmu_server_urls") ?? existingDs.serverUrls
            let authOrigins = fStringList("danmu_authorized_credential_origins") ?? existingDs.authorizedCredentialOrigins
            let pendingOrigins = fStringList("danmu_pending_auth_origins") ?? existingDs.pendingAuthOrigins
            let dismissedOrigins = fStringList("danmu_dismissed_auth_origins") ?? existingDs.dismissedAuthOrigins
            let ds = DanmuSettings(
                enabled: fBool("danmu_enabled") ?? existingDs.enabled,
                serverUrls: danmuServerUrls,
                appId: fStr("danmu_app_id") ?? existingDs.appId,
                appSecret: legacySecrets["danmu_app_secret"] ?? existingDs.appSecret,
                opacity: fDouble("danmu_opacity") ?? existingDs.opacity,
                displayArea: fDouble("danmu_display_area") ?? existingDs.displayArea,
                fontSize: fDouble("danmu_font_size") ?? existingDs.fontSize,
                speedMultiplier: fDouble("danmu_speed_multiplier") ?? existingDs.speedMultiplier,
                timeOffsetMs: fInt("danmu_time_offset_ms") ?? existingDs.timeOffsetMs,
                showScroll: fBool("danmu_show_scroll") ?? existingDs.showScroll,
                showTop: fBool("danmu_show_top") ?? existingDs.showTop,
                showBottom: fBool("danmu_show_bottom") ?? existingDs.showBottom,
                maxRows: fInt("danmu_max_rows") ?? existingDs.maxRows,
                blockRules: fStringList("danmu_block_rules") ?? existingDs.blockRules,
                authorizedCredentialOrigins: authOrigins,
                pendingAuthOrigins: pendingOrigins,
                dismissedAuthOrigins: dismissedOrigins
            )
            storage.saveDanmuSettings(ds)

            let authHints = fStringList("danmu_sources_auth_hints") ?? []
            if !authHints.isEmpty {
                storage.saveDanmuAuthHints(authHints)
            }
            let authHintSet = Set(authHints.compactMap { DanmuService.normalizeOrigin($0) })
            let authorizedSet = Set(authOrigins.compactMap { DanmuService.normalizeOrigin($0) })

            let normalizedOrigins = DanmuService.parseConfiguredOrigins(danmuServerUrls)
            let parsedEntries = normalizedOrigins.map { origin in
                DanmuSourceEntry(
                    url: origin,
                    requiresAuth: authorizedSet.contains(origin) || authHintSet.contains(origin)
                )
            }
            let updatedAt = fInt64("danmu_sources_updated_at") ?? 0
            let revision = fInt("danmu_sources_revision") ?? 0
            let clearedAt = fInt64("danmu_sources_cleared_at") ?? 0
            let initialized = fBool("danmu_sources_initialized")
                ?? (!parsedEntries.isEmpty || updatedAt > 0 || clearedAt > 0)
            let syncDoc = DanmuSourceSyncDocument(
                updatedAt: updatedAt,
                revision: revision,
                clearedAt: clearedAt,
                initialized: initialized,
                sources: parsedEntries
            )
            // Never overwrite sync base with current; restore true sync base only from danmu_sources_sync_base_v1.
            storage.saveDanmuSyncDocuments(current: syncDoc, base: nil)

            if let rawBase = fStr("danmu_sources_sync_base_v1"),
               let baseDoc = parseLegacyDanmuSyncDocument(rawBase)
            {
                storage.saveDanmuSyncBase(baseDoc)
            }
        }

        // 14. AI Config, Profiles, Secrets, OAuth Session, AI Lab Passcode & Usage
        if let rawAiCfg = fStr("marco_ai_config_v1"),
           let cfgData = rawAiCfg.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(AiConfig.self, from: cfgData)
        {
            storage.saveAiConfig(decoded)
        }
        if let rawProfiles = fStr("marco_ai_profiles_v1"),
           let data = rawProfiles.data(using: .utf8),
           let profiles = try? JSONDecoder().decode([AiProviderProfile].self, from: data)
        {
            storage.saveAiProfiles(profiles)
            report.aiProfilesMigrated = profiles.count
            for profile in profiles {
                let secretKey = profile.secretKeychainKey
                if let secData = try? flutterKeychain.data(forAccount: secretKey),
                   let secStr = String(data: secData, encoding: .utf8),
                   !secStr.isEmpty
                {
                    if (try? storage.setAiSecret(secStr, forProfileId: profile.id)) != nil {
                        report.credentialsMigrated += 1
                    }
                } else if let encSec = legacySecrets[secretKey], !encSec.isEmpty {
                    if (try? storage.setAiSecret(encSec, forProfileId: profile.id)) != nil {
                        report.credentialsMigrated += 1
                    }
                }
            }
        }
        if let apiKey = legacySecrets["marco_ai_api_key_v1"], !apiKey.isEmpty {
            if (try? storage.setAiSecret(apiKey)) != nil {
                report.credentialsMigrated += 1
            }
        }
        if let oauthSession = legacySecrets["marco_ai_oauth_session_v1"], !oauthSession.isEmpty {
            storage.saveAiOAuthSessionJson(oauthSession)
            report.credentialsMigrated += 1
        }
        let labTokenCandidate = [
            legacySecrets["marco_ai_lab_token_v1"],
            fStr("marco_ai_lab_unlock_passcode_v1"),
            fStr("windows_ai_lab_unlock_passcode_v1"),
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first(where: { !$0.isEmpty })
        if let labToken = labTokenCandidate {
            storage.saveAiLabPasscodeToken(labToken)
            report.credentialsMigrated += 1
        }
        if let rawUsage = fStr("marco_ai_usage_v1"),
           let usageData = rawUsage.data(using: .utf8),
           let usage = try? JSONDecoder().decode(AiUsageSummary.self, from: usageData)
        {
            storage.saveAiUsageSummary(usage)
        }

        // 15. External Media Library, Emby & Personal Cloud Accounts (all 8 Flutter account formats)
        var mediaAccounts = storage.mediaLibraryAccounts()
        var personalCloudAccounts = storage.personalCloudAccounts()
        let existingEmbyKeys = Set(storage.embyAccounts().map(\.key))
        var migratedEmbyKeys = existingEmbyKeys

        for (defKey, rawVal) in allDefaultsDict {
            guard let jsonStr = rawVal as? String,
                  let jsonData = jsonStr.data(using: .utf8),
                  let jsonObj = try? JSONSerialization.jsonObject(with: jsonData)
            else { continue }

            // 15a. `flutter.localfile.account.<key>` -> Flutter stores a ROOT JSON ARRAY!
            if defKey.hasPrefix("flutter.localfile.account.") {
                let accKey = String(defKey.dropFirst("flutter.localfile.account.".count))
                guard !accKey.isEmpty else { continue }
                if let rawArray = jsonObj as? [[String: Any]] {
                    var remappedItems: [[String: String]] = []
                    var derivedRootPath = ""
                    for item in rawArray {
                        let title = cleanDictStr(item, keys: ["title", "name"])
                        let relPath = cleanDictStr(item, keys: ["relPath"])
                        let absPath = cleanDictStr(item, keys: ["path"])
                        let resolvedPath: String
                        if !relPath.isEmpty {
                            resolvedPath = documentsDir.appendingPathComponent(relPath).path
                        } else {
                            resolvedPath = IOSStorageManager.remapSandboxFilePath(absPath, currentDocumentsDir: documentsDir)
                        }
                        if derivedRootPath.isEmpty {
                            if !relPath.isEmpty && relPath.hasPrefix("MarcoLocalMedia/\(accKey)/") {
                                derivedRootPath = documentsDir.appendingPathComponent("MarcoLocalMedia/\(accKey)").path
                            } else if !resolvedPath.isEmpty {
                                derivedRootPath = (resolvedPath as NSString).deletingLastPathComponent
                            }
                        }
                        remappedItems.append([
                            "title": title.isEmpty ? "本地视频" : title,
                            "relPath": relPath,
                            "path": resolvedPath,
                        ])
                    }
                    var extra: [String: String] = ["itemCount": "\(remappedItems.count)"]
                    if let itemsData = try? JSONSerialization.data(withJSONObject: remappedItems, options: [.sortedKeys]) {
                        extra["itemsJson"] = String(decoding: itemsData, as: UTF8.self)
                    }
                    let account = MediaLibraryAccount(
                        kind: .local,
                        key: accKey,
                        label: "本机影片",
                        path: derivedRootPath,
                        extra: extra
                    )
                    if !mediaAccounts.contains(where: { $0.id == account.id }) {
                        mediaAccounts.append(account)
                        report.mediaAccountsMigrated += 1
                    }
                } else if let dict = jsonObj as? [String: Any] {
                    let rawPath = cleanDictStr(dict, keys: ["path", "relPath"])
                    let resolvedPath = IOSStorageManager.remapSandboxFilePath(rawPath, currentDocumentsDir: documentsDir)
                    let label = cleanDictStr(dict, keys: ["label", "name"])
                    let account = MediaLibraryAccount(
                        kind: .local,
                        key: accKey,
                        label: label.isEmpty ? accKey : label,
                        path: resolvedPath
                    )
                    if !mediaAccounts.contains(where: { $0.id == account.id }) {
                        mediaAccounts.append(account)
                        report.mediaAccountsMigrated += 1
                    }
                }
                continue
            }

            guard let dict = jsonObj as? [String: Any] else { continue }

            // 15b. `flutter.emby.account.<key>` -> upsert EmbyAccount + MediaLibraryAccount(.emby)
            if defKey.hasPrefix("flutter.emby.account.") {
                let accKey = String(defKey.dropFirst("flutter.emby.account.".count))
                guard !accKey.isEmpty else { continue }
                var copy = dict
                if copy["key"] == nil { copy["key"] = accKey }
                if let emby = EmbyAccount.fromDictionary(copy) {
                    let isNew = !migratedEmbyKeys.contains(emby.key)
                    storage.upsertEmbyAccount(emby)
                    migratedEmbyKeys.insert(emby.key)

                    var extra: [String: String] = [:]
                    if !emby.rawRoot.isEmpty { extra["rawRoot"] = emby.rawRoot }
                    let embyMedia = MediaLibraryAccount(
                        kind: .emby,
                        key: emby.key,
                        label: emby.label,
                        baseUrl: emby.baseUrl,
                        username: emby.username,
                        userId: emby.userId,
                        deviceId: emby.deviceId,
                        allowInvalidCert: emby.allowInvalidCert,
                        allowCloudSync: emby.allowCloudSync,
                        extra: extra,
                        updatedAt: emby.updatedAt
                    )
                    if let idx = mediaAccounts.firstIndex(where: { $0.id == embyMedia.id }) {
                        mediaAccounts[idx] = embyMedia
                    } else {
                        mediaAccounts.append(embyMedia)
                    }
                    if !emby.accessToken.isEmpty {
                        try? storage.setMediaLibrarySecret(emby.accessToken, for: embyMedia)
                    }
                    if isNew {
                        report.mediaAccountsMigrated += 1
                    }
                }
                continue
            }

            // 15c. `flutter.cloudlib.account.<key>` -> PersonalCloudAccount
            if defKey.hasPrefix("flutter.cloudlib.account.") {
                let accKey = String(defKey.dropFirst("flutter.cloudlib.account.".count))
                guard !accKey.isEmpty else { continue }
                if let cloudAcc = PersonalCloudAccount.fromDictionary(dict, key: accKey),
                   !personalCloudAccounts.contains(where: { $0.id == cloudAcc.id })
                {
                    personalCloudAccounts.append(cloudAcc)
                    report.mediaAccountsMigrated += 1
                }
                continue
            }

            // 15d. `jellyfin`, `plex`, `webdavlib`, `alist`, `smbnas`
            let dictPrefixes: [(prefix: String, kind: MediaLibraryKind)] = [
                ("flutter.jellyfin.account.", .jellyfin),
                ("flutter.plex.account.", .plex),
                ("flutter.webdavlib.account.", .webdav),
                ("flutter.alist.account.", .alist),
                ("flutter.smbnas.account.", .smb2),
            ]
            for (prefix, kind) in dictPrefixes where defKey.hasPrefix(prefix) {
                let accKey = String(defKey.dropFirst(prefix.count))
                guard !accKey.isEmpty else { continue }
                let baseUrl: String
                let host: String
                let port: Int?
                let path: String
                let shareName: String
                let username: String
                let domain: String
                let userId: String
                let deviceId: String
                let secret: String
                var extra: [String: String] = [:]

                switch kind {
                case .jellyfin:
                    baseUrl = cleanDictStr(dict, keys: ["base", "baseUrl", "serverUrl", "url"])
                    host = cleanDictStr(dict, keys: ["rawHost", "host"])
                    port = (dict["port"] as? NSNumber)?.intValue
                        ?? Int(cleanDictStr(dict, keys: ["rawPort"]))
                    path = cleanDictStr(dict, keys: ["rawSubpath", "path"])
                    shareName = ""
                    username = cleanDictStr(dict, keys: ["username"])
                    domain = ""
                    userId = cleanDictStr(dict, keys: ["userId", "user"])
                    deviceId = cleanDictStr(dict, keys: ["deviceId", "device"])
                    secret = cleanDictStr(dict, keys: ["token", "accessToken"])
                case .plex:
                    baseUrl = cleanDictStr(dict, keys: ["base", "baseUrl", "serverUrl", "url"])
                    host = ""
                    port = nil
                    path = ""
                    shareName = ""
                    username = ""
                    domain = ""
                    userId = ""
                    deviceId = ""
                    secret = cleanDictStr(dict, keys: ["token", "accessToken"])
                case .webdav:
                    baseUrl = cleanDictStr(dict, keys: ["base", "baseUrl", "url"])
                    host = ""
                    port = nil
                    path = cleanDictStr(dict, keys: ["path"])
                    shareName = ""
                    username = cleanDictStr(dict, keys: ["user", "username"])
                    domain = ""
                    userId = ""
                    deviceId = ""
                    secret = cleanDictStr(dict, keys: ["pass", "password"])
                case .alist:
                    baseUrl = cleanDictStr(dict, keys: ["base", "baseUrl", "url"])
                    host = ""
                    port = nil
                    let rawRootPath = cleanDictStr(dict, keys: ["rootPath", "path"])
                    path = rawRootPath.isEmpty ? "/" : rawRootPath
                    shareName = ""
                    username = cleanDictStr(dict, keys: ["user", "username"])
                    domain = ""
                    userId = ""
                    deviceId = ""
                    secret = cleanDictStr(dict, keys: ["token", "accessToken"])
                case .smb2:
                    let companionWebdav = cleanDictStr(dict, keys: ["webdav", "baseUrl"])
                    baseUrl = companionWebdav
                    if !companionWebdav.isEmpty { extra["webdav"] = companionWebdav }
                    host = cleanDictStr(dict, keys: ["host"])
                    port = (dict["port"] as? NSNumber)?.intValue ?? 445
                    path = cleanDictStr(dict, keys: ["path"])
                    shareName = cleanDictStr(dict, keys: ["share", "shareName"])
                    username = cleanDictStr(dict, keys: ["user", "username"])
                    domain = cleanDictStr(dict, keys: ["domain"])
                    userId = ""
                    deviceId = ""
                    secret = cleanDictStr(dict, keys: ["pass", "password"])
                default:
                    continue
                }

                let rawLabel = cleanDictStr(dict, keys: ["label", "name"])
                let fallbackLabel: String = {
                    if !host.isEmpty { return shareName.isEmpty ? host : "\(host)/\(shareName)" }
                    if let parsedHost = URL(string: baseUrl)?.host, !parsedHost.isEmpty { return parsedHost }
                    if !username.isEmpty { return username }
                    return accKey
                }()
                let account = MediaLibraryAccount(
                    kind: kind,
                    key: accKey,
                    label: rawLabel.isEmpty ? fallbackLabel : rawLabel,
                    baseUrl: baseUrl,
                    host: host,
                    port: port,
                    path: path,
                    shareName: shareName,
                    username: username,
                    domain: domain,
                    userId: userId,
                    deviceId: deviceId,
                    allowInvalidCert: cleanDictBool(dict, key: "allowInvalidCert", fallback: false),
                    allowCloudSync: cleanDictBool(dict, key: "allowCloudSync", fallback: kind == .jellyfin),
                    extra: extra,
                    updatedAt: (dict["updatedAt"] as? NSNumber)?.int64Value ?? 0
                )
                if !mediaAccounts.contains(where: { $0.id == account.id }) {
                    mediaAccounts.append(account)
                    if !secret.isEmpty {
                        try? storage.setMediaLibrarySecret(secret, for: account)
                    }
                    report.mediaAccountsMigrated += 1
                }
            }
        }
        if !mediaAccounts.isEmpty { storage.saveMediaLibraryAccounts(mediaAccounts) }
        if !personalCloudAccounts.isEmpty { storage.savePersonalCloudAccounts(personalCloudAccounts) }

        // 16. Offline Downloads (`marco_downloads.json` in Application Support, /data, or Documents)
        let downloadCandidates = [
            appSupportDir.appendingPathComponent("marco_downloads.json"),
            appSupportDir.appendingPathComponent("marco_downloads.json.bak"),
            appSupportDir.appendingPathComponent("data", isDirectory: true).appendingPathComponent("marco_downloads.json"),
            appSupportDir.appendingPathComponent("data", isDirectory: true).appendingPathComponent("marco_downloads.json.bak"),
            documentsDir.appendingPathComponent("marco_downloads.json"),
            documentsDir.appendingPathComponent("marco_downloads.json.bak"),
        ]
        if storage.downloadTasks().isEmpty {
            for dlFile in downloadCandidates where FileManager.default.fileExists(atPath: dlFile.path) {
                guard let data = try? Data(contentsOf: dlFile), !data.isEmpty else { continue }
                let decodedTasks = decodeDownloadTasksResiliently(data)
                guard !decodedTasks.isEmpty else { continue }
                let normalized = decodedTasks.map { task -> DownloadTask in
                    var copy = task
                    copy.filePath = IOSStorageManager.remapSandboxFilePath(copy.filePath, currentDocumentsDir: documentsDir)
                    if copy.status == .downloading || copy.status == .queued {
                        copy.status = .paused
                    }
                    return copy
                }
                storage.saveDownloadTasks(normalized)
                report.downloadsMigrated = normalized.count
                break
            }
        }

        storage.flushPendingDiskWrites()
        defaults.set(true, forKey: migrationFlagKey)
        return report
    }

    // MARK: - Migration Decode Helpers

    private static func decodeDownloadTasksResiliently(_ data: Data) -> [DownloadTask] {
        let decoder = JSONDecoder()
        if let tasks = try? decoder.decode([DownloadTask].self, from: data) {
            return tasks
        }
        guard let rawArray = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return []
        }
        var out: [DownloadTask] = []
        for elem in rawArray {
            guard JSONSerialization.isValidJSONObject(elem),
                  let elemData = try? JSONSerialization.data(withJSONObject: elem),
                  let task = try? decoder.decode(DownloadTask.self, from: elemData)
            else { continue }
            out.append(task)
        }
        return out
    }

    private static func parseLegacyDanmuSyncDocument(_ rawJson: String) -> DanmuSourceSyncDocument? {
        let trimmed = rawJson.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rawSources = obj["sources"] as? [Any]
        else {
            return nil
        }
        let schema = (obj["schemaVersion"] as? NSNumber)?.intValue ?? DanmuSourceSyncDocument.currentSchemaVersion
        guard schema == DanmuSourceSyncDocument.currentSchemaVersion else { return nil }

        var entries: [DanmuSourceEntry] = []
        var seen = Set<String>()
        for item in rawSources {
            let rawUrl: String
            let reqAuth: Bool
            if let s = item as? String {
                rawUrl = s
                reqAuth = false
            } else if let m = item as? [String: Any], let u = m["url"] as? String {
                rawUrl = u
                reqAuth = (m["requiresAuth"] as? Bool) ?? false
            } else {
                continue
            }
            guard let norm = DanmuService.normalizeOrigin(rawUrl), seen.insert(norm).inserted else { continue }
            entries.append(DanmuSourceEntry(url: norm, requiresAuth: reqAuth))
        }
        let updatedAt = (obj["updatedAt"] as? NSNumber)?.int64Value ?? 0
        let revision = (obj["revision"] as? NSNumber)?.intValue ?? 0
        let clearedAt = (obj["clearedAt"] as? NSNumber)?.int64Value ?? 0
        let initialized = (obj["initialized"] as? Bool) ?? (updatedAt > 0 || revision > 0 || !entries.isEmpty)
        return DanmuSourceSyncDocument(
            schemaVersion: schema,
            updatedAt: max(0, updatedAt),
            revision: max(0, revision),
            clearedAt: max(0, clearedAt),
            initialized: initialized,
            sources: entries
        )
    }

    // MARK: - Crypto Helpers

    private static func deriveLegacyKeystream(key: Data, iv: Data, length: Int) -> Data {
        var result = Data()
        result.reserveCapacity(length)
        let symKey = SymmetricKey(data: key)
        var counter: UInt32 = 0
        while result.count < length {
            var blockInput = Data(iv)
            blockInput.append(UInt8((counter >> 24) & 0xFF))
            blockInput.append(UInt8((counter >> 16) & 0xFF))
            blockInput.append(UInt8((counter >> 8) & 0xFF))
            blockInput.append(UInt8(counter & 0xFF))
            let mac = Data(HMAC<SHA256>.authenticationCode(for: blockInput, using: symKey))
            let remaining = length - result.count
            result.append(mac.prefix(remaining))
            counter &+= 1
        }
        return result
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
