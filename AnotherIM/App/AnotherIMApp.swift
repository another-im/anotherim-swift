import SwiftUI
import UIKit

@main
struct AnotherIMApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var env = AppEnvironment.makeDefault()

    init() {
        UINavigationBar.appearance().prefersLargeTitles = true
        UISearchBar.appearance().tintColor = UIColor(Color.Material.Elements.active)
    }

    var body: some Scene {
        WindowGroup {
            RootScreen()
                .environmentObject(env)
                .onChange(of: scenePhase) { _, newPhase in
                    Task {
                        await env.handleScenePhase(newPhase)
                    }
                }
                .task {
                    await env.bootstrap()
                    appDelegate.bind(env: env)
                    await env.bootstrapPushNotifications()
                    await env.handleScenePhase(scenePhase)
                }
        }
    }
}
