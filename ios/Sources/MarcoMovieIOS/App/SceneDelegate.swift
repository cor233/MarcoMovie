// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Multi-Scene Window Delegate (iPhone & iPadOS Stage Manager / Split View)

import MarcoIOSCore
import UIKit

public final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    public var window: UIWindow?
    private var rootCoordinator: RootNavigationCoordinator?

    public func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let processInfo = ProcessInfo.processInfo
        if processInfo.isiOSAppOnMac || processInfo.isMacCatalystApp {
            windowScene.title = "Marco Movie"
            windowScene.sizeRestrictions?.minimumSize = CGSize(width: 760, height: 540)
            windowScene.sizeRestrictions?.maximumSize = CGSize(
                width: CGFloat.greatestFiniteMagnitude,
                height: CGFloat.greatestFiniteMagnitude
            )
        }

        let window = UIWindow(windowScene: windowScene)
        MarcoThemeManager.shared.apply(to: window)
        window.tintColor = MarcoColors.accentTint

        #if DEBUG || targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            && !SimulatorVerificationHook.isVerifyModeEnabled
        {
            let idleHost = UIViewController()
            idleHost.view.backgroundColor = MarcoColors.canvasBackground
            window.rootViewController = idleHost
            window.makeKeyAndVisible()
            self.window = window
            self.rootCoordinator = nil
            return
        }
        #endif

        let coordinator = RootNavigationCoordinator()
        window.rootViewController = coordinator
        window.makeKeyAndVisible()

        self.window = window
        self.rootCoordinator = coordinator

        if let urlContext = connectionOptions.urlContexts.first {
            handleIncomingDeepLink(urlContext.url)
        }

        SimulatorVerificationHook.applyIfNeeded(to: coordinator)
    }

    public func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url else { return }
        handleIncomingDeepLink(url)
    }

    public func sceneWillEnterForeground(_ scene: UIScene) {
        NetworkPathTransitionCoordinator.shared.sampleNow(trigger: "sceneWillEnterForeground")
    }

    public func sceneDidBecomeActive(_ scene: UIScene) {
        NetworkPathTransitionCoordinator.shared.sampleNow(trigger: "sceneDidBecomeActive")
        AppStateStore.shared.handleSceneDidBecomeActive()
    }

    public func sceneDidEnterBackground(_ scene: UIScene) {
        AppStateStore.shared.handleSceneDidEnterBackground()
        AppStateStore.shared.storage.flushPendingDiskWrites()
    }

    private func handleIncomingDeepLink(_ url: URL) {
        Task { @MainActor [weak self] in
            guard let self = self, let root = self.rootCoordinator else { return }
            do {
                guard let message = try await AppStateStore.shared.handleDeepLink(url) else { return }
                let alert = UIAlertController(title: "配置绑定", message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "好的", style: .default))
                MarcoModalPresenter.topPresenter(from: root).present(alert, animated: true)
            } catch {
                let alert = UIAlertController(title: "配置绑定失败", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "好的", style: .default))
                MarcoModalPresenter.topPresenter(from: root).present(alert, animated: true)
            }
        }
    }
}
