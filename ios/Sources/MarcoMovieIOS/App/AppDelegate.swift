// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Pure UIKit Multi-Scene Application Delegate

import AVFoundation
import MarcoIOSCore
import UIKit

@main
public final class AppDelegate: UIResponder, UIApplicationDelegate {
    public func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        configureAudioSession()
        NetworkPathTransitionCoordinator.shared.startMonitoring()
        // Initialize central state store and run idempotent Flutter migration early.
        _ = AppStateStore.shared
        return true
    }

    public func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(
            name: "Default Configuration",
            sessionRole: connectingSceneSession.role
        )
        config.delegateClass = SceneDelegate.self
        return config
    }

    public func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        let rootVC = window?.rootViewController ?? Self.fallbackKeyWindowRootViewController(in: application)
        return Self.resolvedSupportedOrientations(for: rootVC)
    }

    @MainActor
    public static func resolvedSupportedOrientations(
        for rootViewController: UIViewController?,
        idiom: UIUserInterfaceIdiom = UIDevice.current.userInterfaceIdiom
    ) -> UIInterfaceOrientationMask {
        let info = ProcessInfo.processInfo
        if info.isiOSAppOnMac || info.isMacCatalystApp {
            return .all
        }

        guard let root = rootViewController else {
            return idiom == .pad ? .all : .portrait
        }

        if let activePlayer = findActiveCinemaPlayer(startingFrom: root) {
            return activePlayer.supportedInterfaceOrientations
        }

        if idiom == .pad {
            return .all
        }

        // V23: Delegate to `root.supportedInterfaceOrientations` (including `RootNavigationCoordinator`),
        // unlocking folded iPhone Duo outer cover landscape rotation (`.allButUpsideDown`) while keeping
        // standard single-screen straight iPhones strictly `.portrait`.
        return root.supportedInterfaceOrientations
    }

    @MainActor
    private static func unwrapCinemaPlayer(from controller: UIViewController) -> CinemaPlayerViewController? {
        guard !controller.isBeingDismissed else { return nil }
        if let player = controller as? CinemaPlayerViewController {
            return player
        }
        if let nav = controller as? UINavigationController,
           let top = nav.topViewController,
           !top.isBeingDismissed,
           let player = top as? CinemaPlayerViewController
        {
            return player
        }
        return nil
    }

    @MainActor
    private static func findActiveCinemaPlayer(startingFrom root: UIViewController) -> CinemaPlayerViewController? {
        var activePlayer: CinemaPlayerViewController? = unwrapCinemaPlayer(from: root)
        var current: UIViewController = root
        while let presented = current.presentedViewController, !presented.isBeingDismissed {
            if let player = unwrapCinemaPlayer(from: presented) {
                activePlayer = player
            }
            current = presented
        }
        if let found = activePlayer {
            return found
        }
        for child in root.children where !child.isBeingDismissed {
            if let found = findActiveCinemaPlayer(startingFrom: child) {
                return found
            }
        }
        return nil
    }

    @MainActor
    private static func fallbackKeyWindowRootViewController(in application: UIApplication) -> UIViewController? {
        for scene in application.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            if let keyRoot = windowScene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
                return keyRoot
            }
            if let firstRoot = windowScene.windows.first?.rootViewController {
                return firstRoot
            }
        }
        return nil
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay, .allowBluetoothA2DP])
        } catch {
            // Audio session activation is retried when playback begins.
        }
    }
}
