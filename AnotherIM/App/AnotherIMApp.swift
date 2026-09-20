import SwiftUI
import UIKit

@main
struct AnotherIMApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("AppAppearance") private var appearance: AppAppearance = .system

    init() {
        UINavigationBar.appearance().prefersLargeTitles = true
        UISearchBar.appearance().tintColor = UIColor(SharedStyle.Colors.Elements.active)
    }

    var body: some Scene {
        WindowGroup {
            RootScreen()
                .environmentObject(appDelegate.env)
                .environmentObject(appDelegate.env.avatars)
                .preferredColorScheme(appearance.colorScheme)
                .onChange(of: scenePhase) { _, phase in
                    Task {
                        await appDelegate.env.handleScenePhase(phase)
                    }
                }
                .task {
                    await appDelegate.env.bootstrap()
                    await appDelegate.env.bootstrapPushNotifications()
                    await appDelegate.env.handleScenePhase(scenePhase)
                }
        }
    }
}
