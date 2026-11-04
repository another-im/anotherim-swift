#if DEBUG
import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import LockCore
import LockUI
import OnboardingUI
import SwiftUI

/// The app over the fixtures, for the UI tests: `-UITestFixtures [shell|welcome|lock|setup]`
/// opens that screen with no store, network or push. Debug builds only.
struct FixtureRoot: View {
    let screen: String
    @AppStorage(Appearance.key) private var appearance: Appearance = .system
    @AppStorage(AccentChoice.storageKey) private var accent = AccentChoice.indigo
    @State private var clients = ShellClients.fixtures()

    /// The screen the launch arguments ask for, or nil for the live app.
    static var screen: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-UITestFixtures") else { return nil }
        return arguments.indices.contains(index + 1) ? arguments[index + 1] : "shell"
    }

    var body: some View {
        Group {
            switch screen {
            case "welcome": WelcomeView(client: .fixture())
            case "lock": LockScreen(model: LockModel(mode: .unlock, client: .fixture(needsPin: true)))
            case "setup": LockScreen(model: LockModel(mode: .setUp, client: .fixture()))
            default: AppShell(clients: clients)
            }
        }
        .tint(accent.color)
        #if os(iOS)
        .toggleStyle(.systemSwitch)
        #endif
        .preferredColorScheme(appearance.colorScheme)
    }
}

extension ShellClients {
    @MainActor
    static func fixtures() -> ShellClients {
        let calls = CallsClient.fixture()
        return ShellClients(
            settings: .fixture(), accounts: .fixture(), onboarding: .fixture(), chatList: .fixture(),
            conversation: .fixture(), compose: .fixture(), details: .fixture(), media: .fixture(),
            security: .fixture(), lock: .fixture(), calls: calls, callVideo: { _ in AnyView(Color.black) },
            contacts: .fixture(), avatars: .none, call: { _, _ in }
        )
    }
}
#endif
