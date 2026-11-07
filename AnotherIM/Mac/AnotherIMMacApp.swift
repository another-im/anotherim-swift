import AnotherDesign
import AnotherModels
import OnboardingUI
import SettingsUI
import SwiftUI

/// The macOS app: the UI over the app's environment, the shell's menu
/// commands, and the Settings window.
@main
struct AnotherIMMacApp: App {
    @StateObject private var env = AppEnvironment.makeDefault()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Appearance.key) private var appearance: Appearance = .system
    /// Read so a new accent redraws the app (`Color.accent` reads it).
    @AppStorage(AccentChoice.storageKey) private var accent = AccentChoice.indigo

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if let screen = FixtureRoot.screen {
                    FixtureRoot(screen: screen)
                } else {
                    live
                }
                #else
                live
                #endif
            }
            .frame(minWidth: 640, minHeight: 480)
        }
        .defaultSize(width: 1200, height: 780)
        .commands { ShellCommands() }
        Settings {
            Group {
                if env.rootState == .main {
                    MacSettings(env: env)
                } else if case .welcome = env.rootState {
                    ContentUnavailableView {
                        Label("No Account", systemImage: "person.crop.circle")
                    } description: {
                        Text("Settings open once an account is signed in and turned on.")
                    }
                    .frame(width: 560, height: 320)
                } else {
                    ContentUnavailableView {
                        Label("Locked", systemImage: "lock.fill")
                    } description: {
                        Text("Settings open once the app is unlocked.")
                    }
                    .frame(width: 560, height: 320)
                }
            }
            .tint(accent.color)
            .preferredColorScheme(appearance.colorScheme)
        }
    }
}

extension AnotherIMMacApp {
    private var live: some View {
        LiveRoot(env: env)
            .task {
                await env.bootstrap()
                await env.handleScenePhase(scenePhase)
            }
            .onChange(of: scenePhase) { _, phase in
                Task { await env.handleScenePhase(phase) }
            }
    }
}

/// The Settings window, its Add Account a sheet inside it.
private struct MacSettings: View {
    let env: AppEnvironment
    @State private var addingAccount = false

    var body: some View {
        SettingsView(settings: .live(env), accounts: .live(env), security: .live(env), lock: .newPin(env), onAddAccount: { addingAccount = true })
            .sheet(isPresented: $addingAccount) {
                AddAccountView(client: .live(env))
                    .frame(minWidth: 460, minHeight: 560)
            }
    }
}
