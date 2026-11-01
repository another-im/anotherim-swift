import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import LockCore
import LockUI
import OnboardingUI
import SettingsCore
import SettingsUI
import SwiftUI
import TranscriptSpikeUI

/// The macOS app: the new UI over the app's environment (the storage gate,
/// the welcome, the shell) and the Settings window. Launch arguments show a
/// screen on fixtures instead; `-ShellFixtures YES` the shell alone.
@main
struct AnotherIMMacApp: App {
    @StateObject private var env = AppEnvironment.makeDefault()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            if UserDefaults.standard.bool(forKey: "TranscriptSpike") {
                TranscriptSpikeView()
                    .frame(minWidth: 480, minHeight: 600)
            } else if UserDefaults.standard.bool(forKey: "WelcomeScreen") {
                WelcomeView(client: .fixture())
                    .frame(minWidth: 480, minHeight: 640)
            } else if UserDefaults.standard.bool(forKey: "SettingsScreen") {
                SettingsView(settings: .fixture(), accounts: .fixture())
            } else if let mode = UserDefaults.standard.string(forKey: "LockScreen") {
                LockScreen(model: LockModel(mode: mode == "setup" ? .setUp : .unlock, client: .fixture()))
                    .frame(minWidth: 480, minHeight: 600)
            } else if UserDefaults.standard.bool(forKey: "ComponentGallery") {
                ComponentGallery()
                    .frame(minWidth: 480, minHeight: 1100)
            } else if UserDefaults.standard.bool(forKey: "DesignGallery") {
                DesignGallery()
                    .frame(minWidth: 480, minHeight: 600)
            } else if UserDefaults.standard.bool(forKey: "ShellFixtures") {
                AppShell(settings: .fixture(), accounts: .fixture(), onboarding: .fixture(), chatList: .fixture())
                    .frame(minWidth: 640, minHeight: 480)
            } else {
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
        }
        .defaultSize(width: 1200, height: 780)
        Settings {
            if env.rootState == .main {
                SettingsView(settings: .live(env), accounts: .live(env))
            } else {
                Text("Settings open once the app is unlocked.")
                    .padding()
            }
        }
    }
}
