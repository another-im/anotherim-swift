import SwiftUI

/// The iOS app: the UI over the app's environment, which the delegate owns
/// for push.
@main
struct AnotherIMApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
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
    }

    private var live: some View {
        LiveRoot(env: appDelegate.env)
            .onChange(of: scenePhase) { _, phase in
                Task { await appDelegate.env.handleScenePhase(phase) }
            }
            .task {
                await appDelegate.env.bootstrap()
                await appDelegate.env.bootstrapPushNotifications()
                await appDelegate.env.handleScenePhase(scenePhase)
            }
    }
}
