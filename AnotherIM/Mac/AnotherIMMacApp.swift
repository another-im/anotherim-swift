import AnotherDesign
import AnotherModels
import SettingsUI
import SwiftUI

/// The macOS app: the UI over the app's environment, and the Settings window.
@main
struct AnotherIMMacApp: App {
    @StateObject private var env = AppEnvironment.makeDefault()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Appearance.key) private var appearance: Appearance = .system

    var body: some Scene {
        WindowGroup {
            LiveRoot(env: env)
                .frame(minWidth: 640, minHeight: 480)
                .task {
                    await env.bootstrap()
                    await env.handleScenePhase(scenePhase)
                }
                .onChange(of: scenePhase) { _, phase in
                    Task { await env.handleScenePhase(phase) }
                }
        }
        .defaultSize(width: 1200, height: 780)
        Settings {
            Group {
                if env.rootState == .main {
                    SettingsView(settings: .live(env), accounts: .live(env), security: .live(env))
                } else {
                    Text("Settings open once the app is unlocked.")
                        .padding()
                }
            }
            .tint(.accent)
            .preferredColorScheme(appearance.colorScheme)
        }
    }
}
