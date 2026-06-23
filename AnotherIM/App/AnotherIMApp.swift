import SwiftUI
import UIKit

@main
struct AnotherIMApp: App {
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
                .task {
                    await env.bootstrap()
                    appDelegate.bind(env: env)
                    await env.bootstrapPushNotifications()
                }
        }
    }
}
