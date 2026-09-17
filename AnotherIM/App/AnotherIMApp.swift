import SwiftUI
import UIKit

@main
struct AnotherIMApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("AppAppearance") private var appearance: AppAppearance = .system
    @StateObject private var env = AppEnvironment.makeDefault()

    init() {
        UINavigationBar.appearance().prefersLargeTitles = true
        UISearchBar.appearance().tintColor = UIColor(SharedStyle.Colors.Elements.active)
    }

    var body: some Scene {
        WindowGroup {
            RootScreen()
                .environmentObject(env)
                .environmentObject(env.avatars)
                .preferredColorScheme(appearance.colorScheme)
                .onChange(of: scenePhase) { _, phase in
                    Task {
                        await env.handleScenePhase(phase)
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
