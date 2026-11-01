import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import CTacky
import LockCore
import LockUI
import OnboardingUI
import SettingsCore
import SettingsUI
import SwiftUI
import TranscriptSpikeUI

/// The macOS app: the new UI's shell and the Settings window, with the
/// backend linked in -- `tacky_destroy` taken as a value makes the linker
/// resolve the archive's macOS slice.
@main
struct AnotherIMMacApp: App {
    private let backendLinked: Any = tacky_destroy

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
                // Fixtures until the Mac has AppEnvironment (UI-REDESIGN.md, FeatureLock).
                LockScreen(model: LockModel(mode: mode == "setup" ? .setUp : .unlock, client: .fixture()))
                    .frame(minWidth: 480, minHeight: 600)
            } else if UserDefaults.standard.bool(forKey: "ComponentGallery") {
                ComponentGallery()
                    .frame(minWidth: 480, minHeight: 1100)
            } else if UserDefaults.standard.bool(forKey: "DesignGallery") {
                DesignGallery()
                    .frame(minWidth: 480, minHeight: 600)
            } else {
                AppShell(settings: .fixture(), accounts: .fixture(), onboarding: .fixture())
                    .frame(minWidth: 640, minHeight: 480)
            }
        }
        .defaultSize(width: 1200, height: 780)
        Settings {
            // Fixtures until the Mac has AppEnvironment (UI-REDESIGN.md, FeatureSettings).
            SettingsView(settings: .fixture(), accounts: .fixture())
        }
    }
}
