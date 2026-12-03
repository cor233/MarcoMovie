// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation
import XCTest
@testable import MarcoIOSCore

final class FlutterLegacyMigrationTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarcoIOSMigrationTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let dir = tempRoot {
            try? FileManager.default.removeItem(at: dir)
        }
        try super.tearDownWithError()
    }

    func testSecureCredentialsEncRoundTripAndTamperRejection() throws {
        let original: [String: String] = [
            "webdav_pass": "app-secret-pass-42",
            "netdisk_quark_cookie": "__pus=quark_token_abcdef; __puus=puus_123456",
            "marco_ai_api_key_v1": "sk-test-1234567890abcdef",
        ]
        let encrypted = try LegacyFlutterMigrator.encryptLegacySecureCredentialsForTesting(
            original,
            host: "mobile_marco_credential_key"
        )
        let decrypted = LegacyFlutterMigrator.decryptLegacySecureCredentialsFile(
            encrypted,
            hostCandidates: ["mobile_marco_credential_key"]
        )
        XCTAssertEqual(decrypted, original)

        // Flip a character in the ciphertext -> HMAC verification must fail cleanly
        var payloadStr = String(decoding: encrypted, as: UTF8.self)
        let lastChar = payloadStr.removeLast()
        payloadStr.append(lastChar == "a" ? "b" : "a")
        XCTAssertNil(
            LegacyFlutterMigrator.decryptLegacySecureCredentialsFile(
                Data(payloadStr.utf8),
                hostCandidates: ["mobile_marco_credential_key"]
            )
        )
    }

    func testPbkdf2AndLegacySha256PrivacyPinVerificationAndUpgrade() throws {
        let storageDir = tempRoot.appendingPathComponent("pin_storage", isDirectory: true)
        let keychain = InMemoryKeychainStore()
        let suiteName = "com.pilipala.test.pin.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let storage = IOSStorageManager(storageDirectory: storageDir, keychain: keychain, defaults: defaults)
        XCTAssertFalse(storage.hasPrivacyPin())

        // 1. Current PBKDF2-SHA256 hash format
        try storage.setPrivacyPin("258099")
        XCTAssertTrue(storage.hasPrivacyPin())
        XCTAssertEqual(storage.privacyPinExpectedLength(), 6)
        XCTAssertTrue(storage.storedPrivacyPinHash()?.hasPrefix("pbkdf2:sha256:6:100000:") == true)
        XCTAssertTrue(storage.verifyPrivacyPin("258099"))
        XCTAssertFalse(storage.verifyPrivacyPin("258098"))

        // 2. Legacy Flutter sha256:<len>:<sha256("mm_pin_v1:<pin>")> upgrades transparently to PBKDF2
        let legacyDigest = SHA256.hash(data: Data("mm_pin_v1:1357".utf8))
            .map { String(format: "%02x", $0) }.joined()
        try storage.setStoredPrivacyPinHashVerbatim("sha256:4:\(legacyDigest)")
        XCTAssertEqual(storage.privacyPinExpectedLength(), 4)
        XCTAssertFalse(storage.verifyPrivacyPin("9999"))
        XCTAssertTrue(storage.verifyPrivacyPin("1357"))
        XCTAssertTrue(storage.storedPrivacyPinHash()?.hasPrefix("pbkdf2:sha256:4:100000:") == true)
    }

    func testEndToEndLegacyFlutterMigrationPreservesAllDataAndIsIdempotent() throws {
        let suiteName = "com.pilipala.test.mig.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyAppSupport = tempRoot.appendingPathComponent("legacy_app_support", isDirectory: true)
        let legacyDocs = tempRoot.appendingPathComponent("legacy_docs", isDirectory: true)
        let nativeStorageDir = tempRoot.appendingPathComponent("native_storage", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyAppSupport, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacyDocs, withIntermediateDirectories: true)

        let rawCmsJson = """
        {"sites":[{"key":"demo_vod","name":"演示点播","type":1,"api":"https://cms.marco.test/api.php/provide/vod/"}]}
        """
        let legacySubs: [[String: Any]] = [[
            "id": "sub_legacy_1",
            "name": "主订阅",
            "url": "https://sub.marco.test/config.json",
            "rawContent": rawCmsJson,
            "group": "默认分组",
            "isPrivate": false,
            "enabled": true,
            "updatedAt": 1_700_000_000_000,
        ]]
        let subsFile = legacyAppSupport.appendingPathComponent("subscriptions.json")
        try JSONSerialization.data(withJSONObject: legacySubs).write(to: subsFile)

        let legacyHist: [[String: Any]] = [[
            "site": "demo_vod",
            "id": "vod_101",
            "title": "星际漫游",
            "poster": "https://img.marco.test/poster.jpg",
            "line": "默认线路",
            "episode": "第02集",
            "index": 1,
            "position": 420_000,
            "duration": 2_400_000,
            "updated": 1_700_000_050_000,
        ]]
        let histFile = legacyAppSupport.appendingPathComponent("watch_history.json")
        try JSONSerialization.data(withJSONObject: legacyHist).write(to: histFile)

        // Legacy encrypted credentials file + legacy Flutter Keychain
        let encSecrets: [String: String] = [
            "webdav_pass": "webdav-secret-99",
            "netdisk_quark_cookie": "__pus=quark_session_valid_01; __puus=quark_puus_valid_01",
            "netdisk_uc_cookie": "__pus=uc_session_valid_02; __puus=uc_puus_valid_02",
            "netdisk_baidu_cookie": "BDUSS=baidu_valid_token_987654; STOKEN=abc",
            "netdisk_ali_token": "ali_token=a1b2c3d4e5f6g7h8i9j0k1l2",
            "netdisk_115_cookie": "UID=123456_A1_1700000; CID=abcdef123456; SEID=0123456789abcdef",
            "danmu_app_secret": "danmu-secret-xyz",
            "spider_gateway_token": "gw-tok-888",
        ]
        let encFile = legacyAppSupport.appendingPathComponent("secure_credentials.enc")
        let encData = try LegacyFlutterMigrator.encryptLegacySecureCredentialsForTesting(encSecrets)
        try encData.write(to: encFile)

        let legacyKeychain = InMemoryKeychainStore(initial: [
            "marco_ai_api_key_v1": Data("sk-legacy-ai-key-987654321".utf8),
        ])

        // Flutter SharedPreferences (`flutter.*`)
        let favJson = String(
            decoding: try JSONSerialization.data(withJSONObject: [[
                "site": "demo_vod",
                "id": "vod_101",
                "title": "星际漫游",
                "poster": "https://img.marco.test/poster.jpg",
                "remarks": "HD",
                "updated": 1_700_000_060_000,
            ]]),
            as: UTF8.self
        )
        let privFavJson = String(
            decoding: try JSONSerialization.data(withJSONObject: [[
                "site": "priv_site",
                "id": "priv_1",
                "title": "私密收藏",
                "updated": 1_700_000_070_000,
            ]]),
            as: UTF8.self
        )
        let pinHash = PrivacyPinCrypto.hashPin("6420")

        defaults.set(favJson, forKey: "flutter.favorites")
        defaults.set(privFavJson, forKey: "flutter.private_favorites")
        defaults.set(["三体", "沙丘2"], forKey: "flutter.global_search_history")
        defaults.set(["私密检索"], forKey: "flutter.private_search_history")
        defaults.set(pinHash, forKey: "flutter.privacy_password")
        defaults.set("mpv", forKey: "flutter.ios_player_engine_mode")
        defaults.set("bt.2446a", forKey: "flutter.ios_mpv_hdr_tone_mapping")
        defaults.set("cinema_vocal", forKey: "flutter.vocal_loudness_preset")
        defaults.set(90, forKey: "flutter.skip_intro_sec")
        defaults.set("https://dav.jianguoyun.com/dav/", forKey: "flutter.webdav_url")
        defaults.set("marco@sync.test", forKey: "flutter.webdav_user")
        defaults.set(true, forKey: "flutter.danmu_enabled")
        defaults.set("https://danmu.marco.test", forKey: "flutter.danmu_server_urls")
        defaults.set("app_demo_01", forKey: "flutter.danmu_app_id")
        defaults.set("http://10.0.2.2:9978", forKey: "flutter.spider_gateway_url")
        defaults.set(true, forKey: "flutter.spider_gateway_enabled")

        let embyDictJson = String(
            decoding: try JSONSerialization.data(withJSONObject: [
                "key": "home_emby",
                "label": "客厅 Emby",
                "serverUrl": "http://10.0.2.2:8096",
                "username": "alice",
                "userId": "u_01",
                "accessToken": "tok_emby_local",
                "allowCloudSync": true,
                "updatedAt": 1_700_000_080_000,
            ]),
            as: UTF8.self
        )
        defaults.set(embyDictJson, forKey: "flutter.emby.account.home_emby")

        // Legacy offline download manifest (active downloading item must normalize to .paused)
        let dlTask = DownloadTask(
            id: "dl_legacy_1",
            siteKey: "demo_vod",
            siteName: "演示点播",
            videoId: "vod_101",
            title: "星际漫游",
            episodeName: "第01集",
            sourceUrl: "https://cdn.marco.test/ep1.mp4",
            status: .downloading,
            progress: 0.45
        )
        let dlFile = legacyDocs.appendingPathComponent("marco_downloads.json")
        try JSONEncoder().encode([dlTask]).write(to: dlFile)

        let nativeKeychain = InMemoryKeychainStore()
        let storage = IOSStorageManager(
            storageDirectory: nativeStorageDir,
            keychain: nativeKeychain,
            defaults: defaults
        )

        let report = LegacyFlutterMigrator.migrateIfNeeded(
            into: storage,
            defaults: defaults,
            legacyApplicationSupportDir: legacyAppSupport,
            legacyDocumentsDir: legacyDocs,
            legacyKeychain: legacyKeychain
        )

        XCTAssertTrue(report.performed)
        XCTAssertFalse(report.alreadyCompleted)
        XCTAssertEqual(report.subscriptionsMigrated, 1)
        XCTAssertEqual(report.watchHistoryMigrated, 1)
        XCTAssertEqual(report.favoritesMigrated, 1)
        XCTAssertEqual(report.privateFavoritesMigrated, 1)
        XCTAssertTrue(report.privacyPinMigrated)
        XCTAssertEqual(report.mediaAccountsMigrated, 1)
        XCTAssertEqual(report.downloadsMigrated, 1)

        // Verify all 5 netdisks + WebDAV + Danmu + AI + Spider Gateway secrets migrated
        XCTAssertEqual(storage.loggedInNetdiskDrives().count, 5)
        XCTAssertEqual(storage.loadWebDavConfig().password, "webdav-secret-99")
        XCTAssertEqual(storage.danmuSettings().appSecret, "danmu-secret-xyz")
        XCTAssertEqual(storage.aiSecret(), "sk-legacy-ai-key-987654321")
        XCTAssertEqual(storage.spiderGatewayConfig().token, "gw-tok-888")
        XCTAssertTrue(storage.verifyPrivacyPin("6420"))

        let prefs = storage.preferences()
        XCTAssertEqual(prefs.iosEngineMode, .mpv)
        XCTAssertEqual(prefs.hdrToneMapping, .bt2446a)
        XCTAssertEqual(prefs.vocalLoudness, .cinemaVocal)
        XCTAssertEqual(prefs.skipIntroSec, 90)
        XCTAssertEqual(storage.downloadTasks().first?.status, .paused)

        // Verify legacy files are NEVER deleted (non-destructive migration)
        XCTAssertTrue(FileManager.default.fileExists(atPath: subsFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: histFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: encFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dlFile.path))

        // Second invocation must be an idempotent no-op
        let secondReport = LegacyFlutterMigrator.migrateIfNeeded(
            into: storage,
            defaults: defaults,
            legacyApplicationSupportDir: legacyAppSupport,
            legacyDocumentsDir: legacyDocs,
            legacyKeychain: legacyKeychain
        )
        XCTAssertFalse(secondReport.performed)
        XCTAssertTrue(secondReport.alreadyCompleted)
    }

    func testWebDavSyncMergePrivacyScrubbingCrossDeviceRemapAndDanmuSidecar() throws {
        // 1. Canonical URL rules including Jianguoyun normalization & sidecar derivation
        let jgy = try WebDavSyncService.resolveWebdavFileUrl("https://dav.jianguoyun.com")
        XCTAssertEqual(jgy, "https://dav.jianguoyun.com/dav/MarcoMovie/marco-movie-sync.json")
        let jgyDav = try WebDavSyncService.resolveWebdavFileUrl("https://dav.jianguoyun.com/dav/")
        XCTAssertEqual(jgyDav, "https://dav.jianguoyun.com/dav/MarcoMovie/marco-movie-sync.json")
        let sidecar = WebDavSyncService.resolveDanmuSidecarUrl(fromMainSyncUrl: jgy)
        XCTAssertEqual(sidecar?.absoluteString, "https://dav.jianguoyun.com/dav/MarcoMovie/marco-movie-sync.danmu.json")

        // 2. Private subscription + history MUST be isolated & scrubbed from outbound sync payload
        let storageDir = tempRoot.appendingPathComponent("sync_storage", isDirectory: true)
        let storage = IOSStorageManager(storageDirectory: storageDir, keychain: InMemoryKeychainStore())
        let pubJson = """
        {"sites":[{"key":"pub_vod","name":"公共源","type":1,"api":"https://pub.marco.test/api.php/provide/vod/"}]}
        """
        let privJson = """
        {"sites":[{"key":"priv_vod","name":"私密源","type":1,"api":"https://priv.marco.test/api.php/provide/vod/"}]}
        """
        let pubRes = try storage.upsertSubscription(
            id: "local_pub_sub",
            name: "公共订阅",
            url: "https://pub.marco.test/sub.json",
            rawContent: pubJson,
            isPrivate: false,
            nowMs: 1_700_001_000_000
        )
        let privRes = try storage.upsertSubscription(
            id: "local_priv_sub",
            name: "隐私订阅",
            url: "https://priv.marco.test/sub.json",
            rawContent: privJson,
            group: "隐私空间",
            isPrivate: true,
            nowMs: 1_700_001_000_000
        )
        let pubSiteKey = CmsSite.canonicalScopedKey(rawKey: "pub_vod", subscriptionId: pubRes.entry.id)
        let privSiteKey = CmsSite.canonicalScopedKey(rawKey: "priv_vod", subscriptionId: privRes.entry.id)

        storage.upsertWatchHistory(WatchHistoryItem(
            site: pubSiteKey, id: "m1", title: "公共电影", position: 120_000, duration: 600_000, updated: 1_700_001_100_000
        ))
        storage.upsertWatchHistory(WatchHistoryItem(
            site: privSiteKey, id: "p1", title: "私密影片", position: 90_000, duration: 500_000, updated: 1_700_001_200_000
        ))

        let sync = WebDavSyncService(storage: storage)
        let exported = try sync.exportSyncPayload(nowMs: 1_700_002_000_000)
        XCTAssertTrue(exported.contains("公共电影"))
        XCTAssertFalse(exported.contains("私密影片"))
        XCTAssertFalse(exported.contains("priv.marco.test"))
        XCTAssertFalse(exported.contains("local_priv_sub"))

        // Merge remote payload with a different device's subscription ID for the same URL -> remaps cleanly
        let remotePayload = """
        {
          "schema": "marco-movie-sync",
          "version": 2,
          "updated": 1700003000000,
          "subscriptions": [
            {
              "id": "remote_device_sub_99",
              "name": "公共订阅",
              "url": "https://pub.marco.test/sub.json",
              "rawContent": "{\\"sites\\":[{\\"key\\":\\"pub_vod\\",\\"name\\":\\"公共源\\",\\"type\\":1,\\"api\\":\\"https://pub.marco.test/api.php/provide/vod/\\"}]}",
              "updatedAt": 1700001000000
            }
          ],
          "watch_history": [
            {
              "site": "sub::remote_device_sub_99::pub_vod",
              "id": "m2",
              "title": "远端同步剧集",
              "position": 300000,
              "duration": 1800000,
              "updated": 1700002500000
            }
          ],
          "favorites": [],
          "tombstones": {}
        }
        """
        let summary = try sync.mergeSyncPayload(remotePayload, nowMs: 1_700_003_500_000)
        XCTAssertTrue(summary.changed)
        let mergedHist = storage.watchHistory()
        XCTAssertTrue(mergedHist.contains(where: { $0.id == "m2" && $0.site == pubSiteKey }))
        XCTAssertTrue(mergedHist.contains(where: { $0.id == "p1" })) // Local private history preserved locally!
        XCTAssertFalse(summary.payloadJson.contains("私密影片")) // Never leaked outbound!
    }

    func testWebdavBindCryptoQrRoundTripAndTamperRejection() throws {
        let key = WebdavBindCrypto.generateKey()
        let qrUrl = try WebdavBindCrypto.buildBindQrUrl(baseEndpointUrl: "http://10.0.2.2:18651", key: key)
        let parsed = WebdavBindCrypto.parseBindQrInput(qrUrl)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.bindUrl, "http://10.0.2.2:18651/bind")
        XCTAssertEqual(parsed?.syncUrl, "http://10.0.2.2:18651/sync")
        XCTAssertEqual(parsed?.key, key)

        let sealed = try WebdavBindCrypto.sealJson(key: key, payload: [
            "url": "https://dav.jianguoyun.com/dav/",
            "user": "alice@sync.test",
            "pass": "secret-pass",
        ])
        let opened = try WebdavBindCrypto.openJson(key: key, envelopeJson: sealed)
        XCTAssertEqual(opened["user"] as? String, "alice@sync.test")
        XCTAssertEqual(opened["pass"] as? String, "secret-pass")

        // Wrong key must throw authenticationFailed
        let wrongKey = WebdavBindCrypto.generateKey()
        XCTAssertThrowsError(try WebdavBindCrypto.openJson(key: wrongKey, envelopeJson: sealed))
    }

    // MARK: - P0/P1 Core Closure Migration Regression Tests

    private func encodeJsonDict(_ dict: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: dict)
        return String(decoding: data, as: UTF8.self)
    }

    private func encodeJsonArray(_ array: [[String: Any]]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: array)
        return String(decoding: data, as: UTF8.self)
    }

    func testDataSubdirectoryPriorityBakFallbackAndWatchHistoryPendingFlush() throws {
        // Sub-case A: `/data` subdirectory takes priority over legacy root files,
        // AND `flutter.watch_history_prefs_pending_flush == true` prefers UserDefaults over stale disk file.
        do {
            let suiteName = "com.pilipala.test.mig.dataprio.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let legacyAppSupport = tempRoot.appendingPathComponent("prio_app_support", isDirectory: true)
            let legacyDataDir = legacyAppSupport.appendingPathComponent("data", isDirectory: true)
            let legacyDocs = tempRoot.appendingPathComponent("prio_docs", isDirectory: true)
            let nativeDir = tempRoot.appendingPathComponent("prio_native", isDirectory: true)
            try FileManager.default.createDirectory(at: legacyDataDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: legacyDocs, withIntermediateDirectories: true)

            let rootSubRaw = """
            {"sites":[{"key":"root_vod","name":"旧根目录源","type":1,"api":"https://root.marco.test/api.php/provide/vod/"}]}
            """
            let dataSubRaw = """
            {"sites":[{"key":"data_vod","name":"新数据目录源","type":1,"api":"https://data.marco.test/api.php/provide/vod/"}]}
            """
            let rootSubsArr: [[String: Any]] = [[
                "id": "sub_root_stale",
                "name": "旧根目录订阅",
                "url": "https://root.marco.test/sub.json",
                "rawContent": rootSubRaw,
                "updatedAt": 1_700_000_000_000,
            ]]
            let dataSubsArr: [[String: Any]] = [[
                "id": "sub_data_fresh",
                "name": "数据子目录订阅",
                "url": "https://data.marco.test/sub.json",
                "rawContent": dataSubRaw,
                "updatedAt": 1_700_000_100_000,
            ]]
            try JSONSerialization.data(withJSONObject: rootSubsArr)
                .write(to: legacyAppSupport.appendingPathComponent("subscriptions.json"))
            try JSONSerialization.data(withJSONObject: dataSubsArr)
                .write(to: legacyDataDir.appendingPathComponent("subscriptions.json"))

            let rootEnc = try LegacyFlutterMigrator.encryptLegacySecureCredentialsForTesting([
                "webdav_pass": "stale-root-pass",
                "danmu_app_secret": "stale-root-danmu",
            ])
            let dataEnc = try LegacyFlutterMigrator.encryptLegacySecureCredentialsForTesting([
                "webdav_pass": "fresh-data-pass",
                "danmu_app_secret": "fresh-data-danmu",
            ])
            try rootEnc.write(to: legacyAppSupport.appendingPathComponent("secure_credentials.enc"))
            try dataEnc.write(to: legacyDataDir.appendingPathComponent("secure_credentials.enc"))

            let diskHistArr: [[String: Any]] = [[
                "site": "data_vod",
                "id": "disk_stale_id",
                "title": "磁盘旧记录",
                "position": 10_000,
                "duration": 100_000,
                "updated": 1_700_000_010_000,
            ]]
            try JSONSerialization.data(withJSONObject: diskHistArr)
                .write(to: legacyDataDir.appendingPathComponent("watch_history.json"))

            let prefsHistJson = try encodeJsonArray([[
                "site": "data_vod",
                "id": "prefs_pending_id",
                "title": "未落盘最新进度",
                "position": 95_000,
                "duration": 100_000,
                "updated": 1_700_000_099_000,
            ]])
            defaults.set(prefsHistJson, forKey: "flutter.watch_history")
            defaults.set(true, forKey: "flutter.watch_history_prefs_pending_flush")
            defaults.set("https://dav.jianguoyun.com/dav/", forKey: "flutter.webdav_url")
            defaults.set("user@sync.test", forKey: "flutter.webdav_user")
            defaults.set("https://danmu.marco.test", forKey: "flutter.danmu_server_urls")

            let storage = IOSStorageManager(
                storageDirectory: nativeDir,
                keychain: InMemoryKeychainStore(),
                defaults: defaults,
                documentsDirectory: legacyDocs
            )
            let report = LegacyFlutterMigrator.migrateIfNeeded(
                into: storage,
                defaults: defaults,
                legacyApplicationSupportDir: legacyAppSupport,
                legacyDocumentsDir: legacyDocs,
                legacyKeychain: InMemoryKeychainStore()
            )
            XCTAssertTrue(report.performed)
            XCTAssertEqual(storage.subscriptions().map(\.id), ["sub_data_fresh"])
            XCTAssertEqual(storage.loadWebDavConfig().password, "fresh-data-pass")
            XCTAssertEqual(storage.danmuSettings().appSecret, "fresh-data-danmu")
            XCTAssertEqual(storage.watchHistory().map(\.id), ["prefs_pending_id"])
            XCTAssertEqual(storage.watchHistory().first?.position, 95_000)
        }

        // Sub-case B: Corrupted primary files under `/data` cleanly fall back to `.bak` backups
        do {
            let suiteName = "com.pilipala.test.mig.bak.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let legacyAppSupport = tempRoot.appendingPathComponent("bak_app_support", isDirectory: true)
            let legacyDataDir = legacyAppSupport.appendingPathComponent("data", isDirectory: true)
            let legacyDocs = tempRoot.appendingPathComponent("bak_docs", isDirectory: true)
            let nativeDir = tempRoot.appendingPathComponent("bak_native", isDirectory: true)
            try FileManager.default.createDirectory(at: legacyDataDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: legacyDocs, withIntermediateDirectories: true)

            // Corrupt primary files in `/data/`
            try Data("{not-valid-json".utf8).write(to: legacyDataDir.appendingPathComponent("subscriptions.json"))
            try Data("[[[corrupted".utf8).write(to: legacyDataDir.appendingPathComponent("watch_history.json"))
            try Data("mm_sec_v1:00:00:00:deadbeef".utf8).write(to: legacyDataDir.appendingPathComponent("secure_credentials.enc"))

            // Valid `.bak` siblings in `/data/` (must take priority over stale root copies)
            let bakSubRaw = """
            {"sites":[{"key":"bak_vod","name":"备份恢复源","type":1,"api":"https://bak.marco.test/api.php/provide/vod/"}]}
            """
            let bakSubsArr: [[String: Any]] = [[
                "id": "sub_bak_ok",
                "name": "备份订阅",
                "url": "https://bak.marco.test/sub.json",
                "rawContent": bakSubRaw,
                "updatedAt": 1_700_000_200_000,
            ]]
            let rootOldSubsArr: [[String: Any]] = [[
                "id": "sub_root_old",
                "name": "根目录旧订阅",
                "url": "https://old.marco.test/sub.json",
                "rawContent": bakSubRaw,
                "updatedAt": 1_700_000_000_000,
            ]]
            try JSONSerialization.data(withJSONObject: bakSubsArr)
                .write(to: legacyDataDir.appendingPathComponent("subscriptions.json.bak"))
            try JSONSerialization.data(withJSONObject: rootOldSubsArr)
                .write(to: legacyAppSupport.appendingPathComponent("subscriptions.json"))

            let bakHistArr: [[String: Any]] = [[
                "site": "bak_vod",
                "id": "hist_from_bak",
                "title": "备份观看记录",
                "position": 55_000,
                "duration": 300_000,
                "updated": 1_700_000_220_000,
            ]]
            try JSONSerialization.data(withJSONObject: bakHistArr)
                .write(to: legacyDataDir.appendingPathComponent("watch_history.json.bak"))

            let bakEnc = try LegacyFlutterMigrator.encryptLegacySecureCredentialsForTesting([
                "webdav_pass": "recovered-from-bak-pass",
            ])
            try bakEnc.write(to: legacyDataDir.appendingPathComponent("secure_credentials.enc.bak"))

            defaults.set(false, forKey: "flutter.watch_history_prefs_pending_flush")
            defaults.set("https://dav.jianguoyun.com/dav/", forKey: "flutter.webdav_url")
            defaults.set("bak@sync.test", forKey: "flutter.webdav_user")

            let storage = IOSStorageManager(
                storageDirectory: nativeDir,
                keychain: InMemoryKeychainStore(),
                defaults: defaults,
                documentsDirectory: legacyDocs
            )
            let report = LegacyFlutterMigrator.migrateIfNeeded(
                into: storage,
                defaults: defaults,
                legacyApplicationSupportDir: legacyAppSupport,
                legacyDocumentsDir: legacyDocs,
                legacyKeychain: InMemoryKeychainStore()
            )
            XCTAssertTrue(report.performed)
            XCTAssertEqual(storage.subscriptions().map(\.id), ["sub_bak_ok"])
            XCTAssertEqual(storage.watchHistory().map(\.id), ["hist_from_bak"])
            XCTAssertEqual(storage.loadWebDavConfig().password, "recovered-from-bak-pass")
            XCTAssertFalse(report.warnings.contains("legacy_secure_credentials_decrypt_failed"))
        }
    }

    func testAllEightLegacyMediaLibraryAccountFormatsMigration() throws {
        let suiteName = "com.pilipala.test.mig.media8.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyAppSupport = tempRoot.appendingPathComponent("media8_support", isDirectory: true)
        let currentDocs = tempRoot.appendingPathComponent("media8_docs", isDirectory: true)
        let nativeDir = tempRoot.appendingPathComponent("media8_native", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyAppSupport, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: currentDocs, withIntermediateDirectories: true)

        // 1. Emby (`base`, `rawRoot`, `user`, `username`, `token`, `device`, `name`, `allowCloudSync`, `allowInvalidCert`, `updatedAt`)
        defaults.set(try encodeJsonDict([
            "base": "https://emby.marco.test/emby",
            "rawRoot": "https://emby.marco.test",
            "user": "emby_uid_01",
            "username": "alice_emby",
            "token": "emby-secret-tok-01",
            "device": "iphone-emby-dev",
            "name": "家庭 Emby",
            "allowCloudSync": false,
            "allowInvalidCert": true,
            "updatedAt": 1_700_001_000_000,
        ]), forKey: "flutter.emby.account.home_emby")

        // 2. Jellyfin (`base`, `user`, `token`, `device`, `label`, `username`)
        defaults.set(try encodeJsonDict([
            "base": "https://jf.marco.test",
            "user": "jf_uid_02",
            "token": "jf-secret-tok-02",
            "device": "iphone-jf-dev",
            "label": "影音 Jellyfin",
            "username": "bob_jf",
            "updatedAt": 1_700_002_000_000,
        ]), forKey: "flutter.jellyfin.account.home_jf")

        // 3. Plex (`base`, `token`)
        defaults.set(try encodeJsonDict([
            "base": "https://plex.marco.test:32400",
            "token": "plex-secret-tok-03",
        ]), forKey: "flutter.plex.account.home_plex")

        // 4. WebDAV (`base`, `user`, `pass` -> Keychain only, NEVER plaintext JSON!)
        defaults.set(try encodeJsonDict([
            "base": "https://dav.marco.test/movies",
            "user": "dav_user",
            "pass": "webdav-secret-pass-04",
        ]), forKey: "flutter.webdavlib.account.nas_dav")

        // 5. AList (`base`, `token`, `rootPath`)
        defaults.set(try encodeJsonDict([
            "base": "https://alist.marco.test:5244",
            "token": "alist-secret-tok-05",
            "rootPath": "/4KMovies",
        ]), forKey: "flutter.alist.account.home_alist")

        // 6. SMB NAS (`host`, `port`, `share`, `user`, `pass` -> Keychain only!, `webdav`)
        defaults.set(try encodeJsonDict([
            "host": "10.0.2.2",
            "port": 445,
            "share": "Cinema",
            "user": "smb_user",
            "pass": "smb-secret-pass-06",
            "webdav": "https://nas-dav.marco.test/cinema",
        ]), forKey: "flutter.smbnas.account.home_smb")

        // 7. Local file library (root JSON ARRAY `[[String: Any]]` + sandbox UUID remapping!)
        let oldContainerUuid = "11111111-2222-3333-4444-555555555555"
        defaults.set(try encodeJsonArray([
            [
                "title": "沙丘2本地原盘",
                "path": "/var/mobile/Containers/Data/Application/\(oldContainerUuid)/Documents/MarcoLocalMedia/loc_01/dune2.mkv",
            ],
            [
                "title": "星际穿越",
                "relPath": "MarcoLocalMedia/loc_01/interstellar.mp4",
                "path": "/var/mobile/Containers/Data/Application/\(oldContainerUuid)/Documents/MarcoLocalMedia/loc_01/interstellar.mp4",
            ],
        ]), forKey: "flutter.localfile.account.loc_01")

        // 8. Personal cloud library (`PersonalCloudAccount`)
        defaults.set(try encodeJsonDict([
            "provider": "quark",
            "folderId": "fid_movies_88",
            "folderName": "4K 电影库",
            "label": "夸克影库",
            "driveId": "drv_quark_88",
            "accountId": "acc_quark_88",
            "cookieAccountId": "ck_88",
            "verifiedCookieAccountIds": ["ck_88"],
            "updatedAt": 1_700_008_000_000,
        ]), forKey: "flutter.cloudlib.account.cloud_quark_88")

        let keychain = InMemoryKeychainStore()
        let storage = IOSStorageManager(
            storageDirectory: nativeDir,
            keychain: keychain,
            defaults: defaults,
            documentsDirectory: currentDocs
        )

        let report = LegacyFlutterMigrator.migrateIfNeeded(
            into: storage,
            defaults: defaults,
            legacyApplicationSupportDir: legacyAppSupport,
            legacyDocumentsDir: currentDocs,
            legacyKeychain: InMemoryKeychainStore()
        )
        XCTAssertTrue(report.performed)
        XCTAssertEqual(report.mediaAccountsMigrated, 8)

        // Verify 1: Emby
        let emby = try XCTUnwrap(storage.embyAccounts().first(where: { $0.key == "home_emby" }))
        XCTAssertEqual(emby.baseUrl, "https://emby.marco.test/emby")
        XCTAssertEqual(emby.rawRoot, "https://emby.marco.test")
        XCTAssertEqual(emby.userId, "emby_uid_01")
        XCTAssertEqual(emby.username, "alice_emby")
        XCTAssertEqual(emby.accessToken, "emby-secret-tok-01")
        XCTAssertEqual(emby.deviceId, "iphone-emby-dev")
        XCTAssertEqual(emby.label, "家庭 Emby")
        XCTAssertFalse(emby.allowCloudSync)
        XCTAssertTrue(emby.allowInvalidCert)
        XCTAssertEqual(emby.updatedAt, 1_700_001_000_000)
        let embyMedia = try XCTUnwrap(storage.mediaLibraryAccounts().first(where: { $0.kind == .emby && $0.key == "home_emby" }))
        XCTAssertEqual(embyMedia.extra["rawRoot"], "https://emby.marco.test")
        XCTAssertEqual(storage.mediaLibrarySecret(for: embyMedia), "emby-secret-tok-01")

        // Verify 2: Jellyfin
        let jf = try XCTUnwrap(storage.mediaLibraryAccounts().first(where: { $0.kind == .jellyfin && $0.key == "home_jf" }))
        XCTAssertEqual(jf.baseUrl, "https://jf.marco.test")
        XCTAssertEqual(jf.userId, "jf_uid_02")
        XCTAssertEqual(jf.username, "bob_jf")
        XCTAssertEqual(jf.deviceId, "iphone-jf-dev")
        XCTAssertEqual(jf.label, "影音 Jellyfin")
        XCTAssertEqual(storage.mediaLibrarySecret(for: jf), "jf-secret-tok-02")

        // Verify 3: Plex
        let plex = try XCTUnwrap(storage.mediaLibraryAccounts().first(where: { $0.kind == .plex && $0.key == "home_plex" }))
        XCTAssertEqual(plex.baseUrl, "https://plex.marco.test:32400")
        XCTAssertEqual(storage.mediaLibrarySecret(for: plex), "plex-secret-tok-03")

        // Verify 4: WebDAV (password in Keychain, NEVER plaintext in media_library_accounts.json)
        let dav = try XCTUnwrap(storage.mediaLibraryAccounts().first(where: { $0.kind == .webdav && $0.key == "nas_dav" }))
        XCTAssertEqual(dav.baseUrl, "https://dav.marco.test/movies")
        XCTAssertEqual(dav.username, "dav_user")
        XCTAssertEqual(storage.mediaWebDavPassword(forAccountId: "nas_dav"), "webdav-secret-pass-04")
        XCTAssertEqual(storage.mediaLibrarySecret(for: dav), "webdav-secret-pass-04")

        // Verify 5: AList
        let alist = try XCTUnwrap(storage.mediaLibraryAccounts().first(where: { $0.kind == .alist && $0.key == "home_alist" }))
        XCTAssertEqual(alist.baseUrl, "https://alist.marco.test:5244")
        XCTAssertEqual(alist.path, "/4KMovies")
        XCTAssertEqual(storage.mediaLibrarySecret(for: alist), "alist-secret-tok-05")

        // Verify 6: SMB NAS (password in Keychain, companion webdav preserved, NEVER plaintext on disk)
        let smb = try XCTUnwrap(storage.mediaLibraryAccounts().first(where: { $0.kind == .smb2 && $0.key == "home_smb" }))
        XCTAssertEqual(smb.host, "10.0.2.2")
        XCTAssertEqual(smb.port, 445)
        XCTAssertEqual(smb.shareName, "Cinema")
        XCTAssertEqual(smb.username, "smb_user")
        XCTAssertEqual(smb.baseUrl, "https://nas-dav.marco.test/cinema")
        XCTAssertEqual(smb.extra["webdav"], "https://nas-dav.marco.test/cinema")
        XCTAssertEqual(storage.mediaSmbPassword(forAccountId: "home_smb"), "smb-secret-pass-06")
        XCTAssertEqual(storage.mediaLibrarySecret(for: smb), "smb-secret-pass-06")

        // Verify neither WebDAV nor SMB passwords leaked into media_library_accounts.json
        let diskJson = try String(
            contentsOf: nativeDir.appendingPathComponent("media_library_accounts.json"),
            encoding: .utf8
        )
        XCTAssertFalse(diskJson.contains("webdav-secret-pass-04"))
        XCTAssertFalse(diskJson.contains("smb-secret-pass-06"))
        XCTAssertFalse(diskJson.contains("jf-secret-tok-02"))
        XCTAssertFalse(diskJson.contains("plex-secret-tok-03"))
        XCTAssertFalse(diskJson.contains("alist-secret-tok-05"))

        // Verify 7: Local file library root JSON array + sandbox UUID remapping
        let local = try XCTUnwrap(storage.mediaLibraryAccounts().first(where: { $0.kind == .local && $0.key == "loc_01" }))
        XCTAssertEqual(local.path, currentDocs.appendingPathComponent("MarcoLocalMedia/loc_01").path)
        XCTAssertEqual(local.extra["itemCount"], "2")
        let itemsJsonStr = try XCTUnwrap(local.extra["itemsJson"])
        XCTAssertFalse(itemsJsonStr.contains(oldContainerUuid))
        let itemsObj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(itemsJsonStr.utf8)) as? [[String: String]]
        )
        XCTAssertEqual(itemsObj.count, 2)
        XCTAssertEqual(itemsObj[0]["path"], currentDocs.appendingPathComponent("MarcoLocalMedia/loc_01/dune2.mkv").path)
        XCTAssertEqual(itemsObj[1]["path"], currentDocs.appendingPathComponent("MarcoLocalMedia/loc_01/interstellar.mp4").path)

        // Verify 8: PersonalCloudAccount
        let cloud = try XCTUnwrap(storage.personalCloudAccounts().first(where: { $0.id == "cloud_quark_88" }))
        XCTAssertEqual(cloud.provider, .quark)
        XCTAssertEqual(cloud.rootFolderId, "fid_movies_88")
        XCTAssertEqual(cloud.rootFolderName, "4K 电影库")
        XCTAssertEqual(cloud.label, "夸克影库")
        XCTAssertEqual(cloud.driveId, "drv_quark_88")
        XCTAssertEqual(cloud.verifiedCookieAccountIds, ["ck_88"])
    }

    func testCmsParseResilientDecodeDownloadManifestOmittedHeadersAndSandboxUuidRemap() throws {
        // 1. CmsParse resilient decode with omitted `headers` (and legacy string `type` + `ext` object)
        let minimalParseJson = #"{"name":"默认解析","url":"https://jx.marco.test/?url=","type":1}"#
        let decodedMinimal = try JSONDecoder().decode(CmsParse.self, from: Data(minimalParseJson.utf8))
        XCTAssertEqual(decodedMinimal.name, "默认解析")
        XCTAssertEqual(decodedMinimal.url, "https://jx.marco.test/?url=")
        XCTAssertEqual(decodedMinimal.type, 1)
        XCTAssertTrue(decodedMinimal.headers.isEmpty)

        let legacyExtParseJson = """
        {"name":"扩展解析","url":"https://jx2.marco.test/?url=","type":"2","ext":{"flag":["qq","qiyi"],"header":{"Referer":"https://jx2.marco.test/"}}}
        """
        let decodedLegacyExt = try JSONDecoder().decode(CmsParse.self, from: Data(legacyExtParseJson.utf8))
        XCTAssertEqual(decodedLegacyExt.type, 2)
        XCTAssertEqual(decodedLegacyExt.flags, ["qq", "qiyi"])
        XCTAssertEqual(decodedLegacyExt.headers["Referer"], "https://jx2.marco.test/")

        // 2. Direct sandbox container UUID remapping
        let currentDocs = tempRoot.appendingPathComponent("remap_docs", isDirectory: true)
        try FileManager.default.createDirectory(at: currentDocs, withIntermediateDirectories: true)
        let legacySandboxPath = "/var/mobile/Containers/Data/Application/11111111-2222-3333-4444-555555555555/Documents/Marco Movie/ep1.mp4"
        let expectedRemapped = currentDocs.appendingPathComponent("Marco Movie/ep1.mp4").path
        XCTAssertEqual(
            IOSStorageManager.remapSandboxFilePath(legacySandboxPath, currentDocumentsDir: currentDocs),
            expectedRemapped
        )

        // 3. `marco_downloads.json` decoding with omitted `headers` + nested `sourceParses` omitting `headers` + UUID remap
        let suiteName = "com.pilipala.test.mig.dl.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyAppSupport = tempRoot.appendingPathComponent("dl_mig_support", isDirectory: true)
        let nativeDir = tempRoot.appendingPathComponent("dl_mig_native", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyAppSupport, withIntermediateDirectories: true)

        let rawDownloadManifest = """
        [
          {
            "id": "dl_omitted_hdr_1",
            "siteKey": "demo_vod",
            "siteName": "测试站",
            "videoId": "v_500",
            "title": "离线剧集",
            "episodeName": "第01集",
            "sourceUrl": "https://cdn.marco.test/ep1.mp4",
            "sourceParses": [
              {"name": "解析A", "url": "https://jx.marco.test/?url=", "type": 1}
            ],
            "status": "downloading",
            "progress": 0.62,
            "filePath": "\(legacySandboxPath)"
          }
        ]
        """
        try Data(rawDownloadManifest.utf8).write(to: currentDocs.appendingPathComponent("marco_downloads.json"))

        let storage = IOSStorageManager(
            storageDirectory: nativeDir,
            keychain: InMemoryKeychainStore(),
            defaults: defaults,
            documentsDirectory: currentDocs
        )
        let report = LegacyFlutterMigrator.migrateIfNeeded(
            into: storage,
            defaults: defaults,
            legacyApplicationSupportDir: legacyAppSupport,
            legacyDocumentsDir: currentDocs,
            legacyKeychain: InMemoryKeychainStore()
        )
        XCTAssertEqual(report.downloadsMigrated, 1)
        let migratedTask = try XCTUnwrap(storage.downloadTasks().first)
        XCTAssertEqual(migratedTask.id, "dl_omitted_hdr_1")
        XCTAssertTrue(migratedTask.headers.isEmpty)
        XCTAssertEqual(migratedTask.sourceParses.count, 1)
        XCTAssertTrue(migratedTask.sourceParses[0].headers.isEmpty)
        XCTAssertEqual(migratedTask.status, .paused)
        XCTAssertEqual(migratedTask.filePath, expectedRemapped)
    }

    func testBidirectionalSiteKeyNormalizationFavoritesSkipsAndOrphanedHistoryGuard() throws {
        let storageDir = tempRoot.appendingPathComponent("bidir_storage", isDirectory: true)
        let storage = IOSStorageManager(storageDirectory: storageDir, keychain: InMemoryKeychainStore())

        let pubRaw = """
        {"sites":[{"key":"alpha","name":"公共源Alpha","type":1,"api":"https://alpha.marco.test/api.php/provide/vod/"}]}
        """
        let privRaw = """
        {"sites":[{"key":"secret_s","name":"私密源S","type":1,"api":"https://secret.marco.test/api.php/provide/vod/"}]}
        """
        _ = try storage.upsertSubscription(
            id: "sub_pub",
            name: "公共订阅",
            url: "https://alpha.marco.test/sub.json",
            rawContent: pubRaw,
            isPrivate: false,
            nowMs: 1_700_010_000_000
        )
        _ = try storage.upsertSubscription(
            id: "sub_priv",
            name: "隐私订阅",
            url: "https://secret.marco.test/sub.json",
            rawContent: privRaw,
            group: "隐私空间",
            isPrivate: true,
            nowMs: 1_700_010_000_000
        )

        let cfg = storage.mergedConfig()
        let canonicalPub = "sub::sub_pub::alpha"
        let suffixedPub = "alpha_sub_pub"
        let barePub = "alpha"
        let canonicalPriv = "sub::sub_priv::secret_s"
        let suffixedPriv = "secret_s_sub_priv"

        // 1. Bidirectional `resolveSite` across all 3 key formats
        XCTAssertEqual(storage.resolveSite(matching: barePub, in: cfg.sites)?.key, canonicalPub)
        XCTAssertEqual(storage.resolveSite(matching: suffixedPub, in: cfg.sites)?.key, canonicalPub)
        XCTAssertEqual(storage.resolveSite(matching: canonicalPub, in: cfg.sites)?.key, canonicalPub)
        XCTAssertEqual(storage.resolveSite(matching: suffixedPriv, in: cfg.sites)?.key, canonicalPriv)

        // 2. Bidirectional `isFavorite` checking BOTH public & private caches + `removeFavorite`
        storage.saveFavoritesRaw([
            FavoriteItem(site: barePub, id: "v_pub_1", title: "公共收藏", updated: 1_700_010_100_000),
        ])
        storage.savePrivateFavorites([
            FavoriteItem(site: suffixedPriv, id: "v_priv_1", title: "私密收藏", updated: 1_700_010_200_000),
        ])
        XCTAssertTrue(storage.isFavorite(site: barePub, id: "v_pub_1"))
        XCTAssertTrue(storage.isFavorite(site: suffixedPub, id: "v_pub_1"))
        XCTAssertTrue(storage.isFavorite(site: canonicalPub, id: "v_pub_1"))
        XCTAssertTrue(storage.isFavorite(site: canonicalPriv, id: "v_priv_1"))
        XCTAssertTrue(storage.isFavorite(site: suffixedPriv, id: "v_priv_1"))

        storage.removeFavorite(site: canonicalPub, id: "v_pub_1", nowMs: 1_700_010_300_000)
        XCTAssertFalse(storage.isFavorite(site: barePub, id: "v_pub_1"))
        XCTAssertFalse(storage.isFavorite(site: canonicalPub, id: "v_pub_1"))
        XCTAssertNotNil(storage.tombstones()["fav:\(barePub)\nv_pub_1"])

        storage.removeFavorite(site: canonicalPriv, id: "v_priv_1", nowMs: 1_700_010_400_000)
        XCTAssertFalse(storage.isFavorite(site: canonicalPriv, id: "v_priv_1"))
        XCTAssertFalse(storage.isFavorite(site: suffixedPriv, id: "v_priv_1"))
        // Private favorite deletion MUST NOT emit any public sync tombstone
        XCTAssertFalse(storage.tombstones().keys.contains(where: { $0.contains("v_priv_1") }))

        // 3. Bidirectional `videoSkipRecord` lookup
        storage.setVideoSkipRecord(VideoSkipRecord(intro: 95, outro: 130, updated: 1_700_010_500_000), for: "\(barePub)\nv_skip_1")
        XCTAssertEqual(storage.videoSkipRecord(for: "\(canonicalPub)\nv_skip_1")?.intro, 95)
        XCTAssertEqual(storage.videoSkipRecord(for: "\(suffixedPub)\nv_skip_1")?.outro, 130)
        XCTAssertEqual(
            storage.videoSkipRecord(site: suffixedPub, videoId: "v_skip_1", subscriptionId: "sub_pub", rawSiteKey: barePub)?.intro,
            95
        )

        // 4. Conservative `visiblePublicWatchHistory(for:)` hides private & orphaned legacy entries
        storage.saveWatchHistoryRaw([
            WatchHistoryItem(site: canonicalPub, id: "h_pub_scoped", title: "公共记录1", updated: 500),
            WatchHistoryItem(site: barePub, id: "h_pub_bare", title: "公共记录2", updated: 400),
            WatchHistoryItem(site: canonicalPriv, id: "h_priv_scoped", title: "私密记录", updated: 300),
            WatchHistoryItem(site: "deleted_legacy_site", id: "h_orphan_legacy", title: "孤儿历史记录", updated: 200),
            WatchHistoryItem(site: "emby://account/home_emby", id: "h_emby_ok", title: "Emby影片", updated: 100),
        ])
        let visibleIds = Set(storage.visiblePublicWatchHistory(for: cfg).map(\.id))
        XCTAssertTrue(visibleIds.contains("h_pub_scoped"))
        XCTAssertTrue(visibleIds.contains("h_pub_bare"))
        XCTAssertTrue(visibleIds.contains("h_emby_ok"))
        XCTAssertFalse(visibleIds.contains("h_priv_scoped"))
        XCTAssertFalse(visibleIds.contains("h_orphan_legacy"))
    }

    func testPickerOverridesOrderRemovalsScrapeOverridesAndNewPreferencesMigration() throws {
        let suiteName = "com.pilipala.test.mig.picker.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyAppSupport = tempRoot.appendingPathComponent("picker_support", isDirectory: true)
        let legacyDocs = tempRoot.appendingPathComponent("picker_docs", isDirectory: true)
        let nativeDir = tempRoot.appendingPathComponent("picker_native", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyAppSupport, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: legacyDocs, withIntermediateDirectories: true)

        let subRaw = """
        {
          "sites": [
            {"key": "site_a", "name": "原名A", "type": 1, "api": "https://a.marco.test/api.php/provide/vod/"},
            {"key": "site_b", "name": "原名B", "type": 1, "api": "https://b.marco.test/api.php/provide/vod/"},
            {"key": "site_c", "name": "原名C", "type": 1, "api": "https://c.marco.test/api.php/provide/vod/"},
            {"key": "site_d", "name": "原名D", "type": 1, "api": "https://d.marco.test/api.php/provide/vod/"},
            {"key": "site_e", "name": "原名E", "type": 1, "api": "https://e.marco.test/api.php/provide/vod/"}
          ]
        }
        """
        defaults.set(try encodeJsonArray([[
            "id": "sub_pick",
            "name": "站点定制订阅",
            "url": "https://pick.marco.test/sub.json",
            "rawContent": subRaw,
            "updatedAt": 1_700_020_000_000,
        ]]), forKey: "flutter.saved_subscriptions")

        let pickerOverridesDict: [String: Any] = [
            "sub::sub_pick::site_a": [
                "name": "定制影院A",
                "api": "https://override-a.marco.test/api.php/provide/vod/",
            ] as [String: Any],
            "site_b_sub_pick": [
                "hidden": true,
            ] as [String: Any],
            "sub::sub_pick::site_c": [
                "isPrivate": true,
            ] as [String: Any],
        ]
        defaults.set(try encodeJsonDict(pickerOverridesDict), forKey: "flutter.picker_site_overrides")

        defaults.set(["sub::sub_pick::site_d", "sub::sub_pick::site_a"], forKey: "flutter.picker_site_order")
        defaults.set(["sub::sub_pick::site_e"], forKey: "flutter.picker_removed_sites")

        let epScrapeDict: [String: Any] = [
            "sub_pick::site_a::v1": [
                "customTitle": "三体（剧版）",
                "episodeOffset": 2,
                "sortByEpisodeNumber": true,
                "hideSpecials": true,
                "enabled": true,
                "manualEpisodeMap": ["ep_bonus": 5],
            ] as [String: Any],
        ]
        defaults.set(try encodeJsonDict(epScrapeDict), forKey: "flutter.episode_scrape_overrides_v1")

        let epCalibDict: [String: Any] = [
            "seasonNumber": 1,
            "episodeNumber": 3,
            "workTitle": "漫长的季节",
            "danmuBoundEpisodeId": "ep_999",
        ]
        let seriesScrapeDict: [String: Any] = [
            "series_key_1": [
                "matchedTitle": "漫长的季节",
                "matchedYear": "2023",
                "source": "douban",
                "subjectId": "35183042",
                "episodeOffset": 1,
                "hideSpecials": true,
                "danmuTitleOverride": "漫长的季节",
                "episodeNumberOverrides": ["line_0_ep_0": 1],
                "episodeCalibrations": ["ep_cal_1": epCalibDict],
            ] as [String: Any],
        ]
        defaults.set(try encodeJsonDict(seriesScrapeDict), forKey: "flutter.series_scrape_overrides_v1")

        defaults.set(true, forKey: "flutter.ios_anime4k_lightweight")
        defaults.set(true, forKey: "flutter.ios_mpv_large_buffer")
        defaults.set("4k_hdr", forKey: "flutter.preferred_quality")
        defaults.set("compact", forKey: "flutter.grid_density")
        defaults.set("year_score", forKey: "flutter.card_subtitle_mode")

        let storage = IOSStorageManager(
            storageDirectory: nativeDir,
            keychain: InMemoryKeychainStore(),
            defaults: defaults,
            documentsDirectory: legacyDocs
        )
        let report = LegacyFlutterMigrator.migrateIfNeeded(
            into: storage,
            defaults: defaults,
            legacyApplicationSupportDir: legacyAppSupport,
            legacyDocumentsDir: legacyDocs,
            legacyKeychain: InMemoryKeychainStore()
        )
        XCTAssertTrue(report.performed)

        // Verify picker overrides, order, and removals applied cleanly in `mergedConfig()`
        let cfg = storage.mergedConfig()
        XCTAssertNil(cfg.sites.first(where: { $0.rawKey == "site_b" })) // hidden
        XCTAssertNil(cfg.sites.first(where: { $0.rawKey == "site_e" })) // removed
        let siteA = try XCTUnwrap(cfg.sites.first(where: { $0.rawKey == "site_a" }))
        XCTAssertEqual(siteA.name, "定制影院A")
        XCTAssertEqual(siteA.api, "https://override-a.marco.test/api.php/provide/vod/")
        let siteC = try XCTUnwrap(cfg.sites.first(where: { $0.rawKey == "site_c" }))
        XCTAssertTrue(siteC.isPrivate)
        XCTAssertFalse(cfg.publicAvailableSites.contains(where: { $0.rawKey == "site_c" }))
        XCTAssertEqual(cfg.publicAvailableSites.map(\.rawKey), ["site_d", "site_a"])

        // Verify episode & series scrape overrides
        let epOv = try XCTUnwrap(storage.episodeScrapeOverrides()["sub_pick::site_a::v1"])
        XCTAssertEqual(epOv.customTitle, "三体（剧版）")
        XCTAssertEqual(epOv.episodeOffset, 2)
        XCTAssertTrue(epOv.sortByEpisodeNumber)
        XCTAssertTrue(epOv.hideSpecials)
        XCTAssertTrue(epOv.enabled)
        XCTAssertEqual(epOv.manualEpisodeMap["ep_bonus"], 5)

        let seriesOv = try XCTUnwrap(storage.seriesScrapeOverrides()["series_key_1"])
        XCTAssertEqual(seriesOv.matchedTitle, "漫长的季节")
        XCTAssertEqual(seriesOv.matchedYear, "2023")
        XCTAssertEqual(seriesOv.subjectId, "35183042")
        XCTAssertEqual(seriesOv.danmuTitleOverride, "漫长的季节")
        XCTAssertEqual(seriesOv.episodeNumberOverrides["line_0_ep_0"], 1)
        XCTAssertEqual(seriesOv.episodeCalibrations["ep_cal_1"]?.episodeNumber, 3)
        XCTAssertEqual(seriesOv.episodeCalibrations["ep_cal_1"]?.danmuBoundEpisodeId, "ep_999")

        // Verify new preferences
        let prefs = storage.preferences()
        XCTAssertTrue(prefs.anime4kLightweight)
        XCTAssertTrue(prefs.iosMpvLargeBuffer)
        XCTAssertEqual(prefs.preferredQuality, "4k_hdr")
        XCTAssertEqual(prefs.netdiskQuality, "4k_hdr")
        XCTAssertEqual(prefs.gridDensity, "compact")
        XCTAssertEqual(prefs.cardSubtitleMode, "year_score")
    }

    func testAiPersistenceAndDanmuDisabledMigrationPreservesBlockRulesAndSyncBase() throws {
        // Sub-case A: AI OAuth session, AI Lab Keychain token, AI usage summary + Danmaku disabled migration
        do {
            let suiteName = "com.pilipala.test.mig.aidanmu.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let legacyAppSupport = tempRoot.appendingPathComponent("aidanmu_support", isDirectory: true)
            let legacyDocs = tempRoot.appendingPathComponent("aidanmu_docs", isDirectory: true)
            let nativeDir = tempRoot.appendingPathComponent("aidanmu_native", isDirectory: true)
            try FileManager.default.createDirectory(at: legacyAppSupport, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: legacyDocs, withIntermediateDirectories: true)

            let oauthJson = #"{"provider":"codex_oauth","access_token":"oauth_tok_abc123"}"#
            let legacyKeychain = InMemoryKeychainStore(initial: [
                "marco_ai_oauth_session_v1": Data(oauthJson.utf8),
                "marco_ai_lab_token_v1": Data("MM-LAB-KEYCHAIN-TOKEN-01".utf8),
            ])
            defaults.set("MM-LAB-FALLBACK-PREFS", forKey: "flutter.marco_ai_lab_unlock_passcode_v1")
            defaults.set(
                #"{"monthKey":"2026-11","promptTokens":4200,"completionTokens":1800,"requestCount":19,"updatedAtMs":1700030000000}"#,
                forKey: "flutter.marco_ai_usage_v1"
            )

            // Danmaku explicitly disabled (`flutter.danmu_enabled == false`) MUST still migrate rules, display settings,
            // `danmu_sources_auth_hints`, and `danmu_sources_sync_base_v1` WITHOUT overwriting base with current!
            defaults.set(false, forKey: "flutter.danmu_enabled")
            defaults.set("https://cur.danmu.test\nhttps://extra.danmu.test", forKey: "flutter.danmu_server_urls")
            defaults.set(0.65, forKey: "flutter.danmu_opacity")
            defaults.set(0.35, forKey: "flutter.danmu_display_area")
            defaults.set(24.0, forKey: "flutter.danmu_font_size")
            defaults.set(1.25, forKey: "flutter.danmu_speed_multiplier")
            defaults.set(-1500, forKey: "flutter.danmu_time_offset_ms")
            defaults.set(false, forKey: "flutter.danmu_show_top")
            defaults.set(8, forKey: "flutter.danmu_max_rows")
            defaults.set(["剧透", "re:^广告.*$"], forKey: "flutter.danmu_block_rules")
            defaults.set(["https://cur.danmu.test"], forKey: "flutter.danmu_sources_auth_hints")
            defaults.set(4, forKey: "flutter.danmu_sources_revision")
            defaults.set(1_700_030_500_000, forKey: "flutter.danmu_sources_updated_at")
            defaults.set(
                #"{"schemaVersion":1,"updatedAt":1700030100000,"revision":2,"clearedAt":0,"initialized":true,"sources":[{"url":"https://base-only.danmu.test","requiresAuth":false}]}"#,
                forKey: "flutter.danmu_sources_sync_base_v1"
            )

            let nativeKeychain = InMemoryKeychainStore()
            let storage = IOSStorageManager(
                storageDirectory: nativeDir,
                keychain: nativeKeychain,
                defaults: defaults,
                documentsDirectory: legacyDocs
            )
            let report = LegacyFlutterMigrator.migrateIfNeeded(
                into: storage,
                defaults: defaults,
                legacyApplicationSupportDir: legacyAppSupport,
                legacyDocumentsDir: legacyDocs,
                legacyKeychain: legacyKeychain
            )
            XCTAssertTrue(report.performed)

            // Reload from disk + Keychain to prove full persistence
            let reloaded = IOSStorageManager(
                storageDirectory: nativeDir,
                keychain: nativeKeychain,
                defaults: defaults,
                documentsDirectory: legacyDocs
            )
            XCTAssertEqual(reloaded.aiOAuthSessionJson(), oauthJson)
            XCTAssertEqual(reloaded.aiLabPasscodeToken(), "MM-LAB-KEYCHAIN-TOKEN-01")
            let usage = try XCTUnwrap(reloaded.aiUsageSummary())
            XCTAssertEqual(usage.monthKey, "2026-11")
            XCTAssertEqual(usage.promptTokens, 4200)
            XCTAssertEqual(usage.completionTokens, 1800)
            XCTAssertEqual(usage.totalTokens, 6000)
            XCTAssertEqual(usage.requestCount, 19)

            let ds = reloaded.danmuSettings()
            XCTAssertFalse(ds.enabled)
            XCTAssertEqual(ds.blockRules, ["剧透", "re:^广告.*$"])
            XCTAssertEqual(ds.opacity, 0.65, accuracy: 0.001)
            XCTAssertEqual(ds.displayArea, 0.35, accuracy: 0.001)
            XCTAssertEqual(ds.fontSize, 24.0, accuracy: 0.001)
            XCTAssertEqual(ds.speedMultiplier, 1.25, accuracy: 0.001)
            XCTAssertEqual(ds.timeOffsetMs, -1500)
            XCTAssertFalse(ds.showTop)
            XCTAssertEqual(ds.maxRows, 8)

            XCTAssertEqual(reloaded.danmuAuthHints(), ["https://cur.danmu.test"])
            let currentSync = reloaded.danmuSyncDocument()
            XCTAssertEqual(currentSync.revision, 4)
            XCTAssertEqual(currentSync.sources.map(\.url), ["https://cur.danmu.test", "https://extra.danmu.test"])
            XCTAssertEqual(currentSync.sources.first(where: { $0.url == "https://cur.danmu.test" })?.requiresAuth, true)
            XCTAssertEqual(currentSync.sources.first(where: { $0.url == "https://extra.danmu.test" })?.requiresAuth, false)

            let syncBase = try XCTUnwrap(reloaded.danmuSyncBase())
            XCTAssertEqual(syncBase.revision, 2)
            XCTAssertEqual(syncBase.sources.map(\.url), ["https://base-only.danmu.test"])
        }

        // Sub-case B: Fallback to `flutter.marco_ai_lab_unlock_passcode_v1` when Keychain lacks `marco_ai_lab_token_v1`,
        // AND missing `danmu_sources_sync_base_v1` leaves `danmuSyncBase() == nil` (never overwritten with `current`).
        do {
            let suiteName = "com.pilipala.test.mig.ailabfallback.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let legacyAppSupport = tempRoot.appendingPathComponent("ailab_support", isDirectory: true)
            let legacyDocs = tempRoot.appendingPathComponent("ailab_docs", isDirectory: true)
            let nativeDir = tempRoot.appendingPathComponent("ailab_native", isDirectory: true)
            try FileManager.default.createDirectory(at: legacyAppSupport, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: legacyDocs, withIntermediateDirectories: true)

            defaults.set("MM-PASSCODE-FROM-PREFS-99", forKey: "flutter.marco_ai_lab_unlock_passcode_v1")
            defaults.set(false, forKey: "flutter.danmu_enabled")
            defaults.set("https://only-current.danmu.test", forKey: "flutter.danmu_server_urls")

            let storage = IOSStorageManager(
                storageDirectory: nativeDir,
                keychain: InMemoryKeychainStore(),
                defaults: defaults,
                documentsDirectory: legacyDocs
            )
            _ = LegacyFlutterMigrator.migrateIfNeeded(
                into: storage,
                defaults: defaults,
                legacyApplicationSupportDir: legacyAppSupport,
                legacyDocumentsDir: legacyDocs,
                legacyKeychain: InMemoryKeychainStore()
            )
            XCTAssertEqual(storage.aiLabPasscodeToken(), "MM-PASSCODE-FROM-PREFS-99")
            XCTAssertEqual(storage.danmuSyncDocument().sources.map(\.url), ["https://only-current.danmu.test"])
            XCTAssertNil(storage.danmuSyncBase())
        }
    }
}
