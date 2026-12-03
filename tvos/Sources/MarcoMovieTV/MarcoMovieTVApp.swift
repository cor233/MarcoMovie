// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import MarcoTVCore
import SwiftUI

@main
public struct MarcoMovieTVApp: App {
    @StateObject private var appModel: AppViewModel

    @MainActor public init() {
        #if DEBUG && os(tvOS) && targetEnvironment(simulator)
        if let raw = ProcessInfo.processInfo.environment["MARCO_TEST_SUBSCRIPTION"],
           let url = URL(string: raw), url.scheme == "http", url.host == "127.0.0.1" {
            #if MARCO_SHOWCASE_RECORDING
            SimulatorWindowRecorder.shared.listen()
            #endif
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let storage = TvStorageManager(cachesDirectory: directory, keychain: InMemoryKeychainStore())
            let model = AppViewModel(storage: storage)
            _appModel = StateObject(wrappedValue: model)
            Task {
                try await model.importSubscriptionFromUrl(raw, name: "模拟影院")
                guard ProcessInfo.processInfo.environment["MARCO_TEST_DISCOVER_HISTORY"] == "1",
                      let site = model.activeSite else { return }
                // Seed the isolated simulator profile with films from the same test subscription.
                let home = try await model.cmsClient.fetchHome(site: site)
                for video in home.listing.videos.prefix(3).reversed() {
                    let line = video.lines.first
                    model.recordPlaybackProgress(site: site, video: video,
                                                 lineName: line?.name ?? "", episodeName: line?.episodes.first?.name ?? "正片",
                                                 episodeIndex: 0, positionMs: 1_000, durationMs: 8_000)
                }
            }
            return
        }
        #endif
        _appModel = StateObject(wrappedValue: AppViewModel())
    }

    public var body: some Scene {
        WindowGroup {
            LivingRoomShellView()
                .environmentObject(appModel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if appModel.selectedTab == .discover && appModel.hasConfiguredSources {
                        Color.black.ignoresSafeArea()
                    } else {
                        TvAmbientSoftGlowBackground(
                            themeId: appModel.preferences.ambientTheme,
                            intensity: appModel.preferences.ambientIntensity,
                            posterUrl: appModel.backdropPosterUrl,
                            posterSync: appModel.preferences.ambientPosterSync
                        )
                    }
                }
                .preferredColorScheme(.dark)
        }
    }
}
