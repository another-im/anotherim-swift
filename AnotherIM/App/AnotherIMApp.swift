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
            // The UI redesign, phase 0: `remote.sh run -TranscriptSpike YES`.
            if UserDefaults.standard.bool(forKey: "TranscriptSpike") {
                TranscriptSpikeView()
            } else if UserDefaults.standard.bool(forKey: "WelcomeScreen") {
                WelcomeView(client: .fixture())
            } else if UserDefaults.standard.bool(forKey: "SettingsScreen") {
                SettingsView(settings: .fixture(), accounts: .fixture(), security: .fixture())
            } else if let mode = UserDefaults.standard.string(forKey: "LockScreen") {
                LockScreen(model: LockModel(mode: mode == "setup" ? .setUp : .unlock, client: .fixture()))
            } else if UserDefaults.standard.bool(forKey: "ComponentGallery") {
                ComponentGallery()
            } else if UserDefaults.standard.bool(forKey: "DesignGallery") {
                DesignGallery()
            } else if UserDefaults.standard.bool(forKey: "ShellFixtures") {
                AppShell(clients: .fixture())
            } else {
                rootScreen
            }
        }
    }

    private var rootScreen: some View {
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
