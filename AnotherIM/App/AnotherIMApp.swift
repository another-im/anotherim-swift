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
                .onChange(of: scenePhase) { _, phase in
                    Task {
                        await env.handleScenePhase(phase)
                    }
                }
                .task {
                    await env.bootstrap()
                    #if false
                        // TODO: Restore after pure-C XEP-0357 integration.
                        appDelegate.bind(env: env)
                        await env.bootstrapPushNotifications()
                    #endif
                    await env.handleScenePhase(scenePhase)
                }
        }
    }
}
