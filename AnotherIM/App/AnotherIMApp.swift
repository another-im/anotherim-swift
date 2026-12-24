import SwiftUI
import UIKit

@main
struct AnotherIMApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        UINavigationBar.appearance().prefersLargeTitles = true
        UISearchBar.appearance().tintColor = UIColor(SharedStyle.Colors.Elements.active)
    }

    var body: some Scene {
        WindowGroup {
            RootScreen()
                .modifier(AppLook(env: appDelegate.env))
                .onChange(of: scenePhase) { _, phase in
                    // At once, not in the task: the switcher's picture is
                    // taken as the app goes to the background.
                    let env = appDelegate.env
                    AppSwitcherCover.update(for: phase, storeOpen: env.isStoreOpen)
                    Task {
                        await appDelegate.env.handleScenePhase(phase)
                    }
                }
                // An `xmpp:` link (XEP-0147) tapped elsewhere or read by the
                // Camera: held until a screen that can act on it is up.
                .onOpenURL { url in
                    appDelegate.env.links.receive(url)
                }
                .onAppear(perform: MainScreen.widenFirstMacWindow)
                // The Mac's title bar hidden, the page under it (MacWindowChrome).
                .background {
                    if MacWindowChrome.drawsUnderTitlebar {
                        MacWindowChromeAttacher()
                            .frame(width: 0, height: 0)
                    }
                }
                .task {
                    await appDelegate.env.bootstrap()
                    await appDelegate.env.bootstrapPushNotifications()
                    await appDelegate.env.handleScenePhase(scenePhase, atLaunch: true)
                }
        }
        .commands {
            MainCommands()
        }
    }
}

/// What each window of the app is drawn with, the scene's and the call's (`CallWindow`).
struct AppLook: ViewModifier {
    let env: AppEnvironment
    @AppStorage(AppAppearance.defaultsKey) private var appearance: AppAppearance = .system
    @AppStorage(AppAccent.defaultsKey) private var accent: AppAccent = .blue

    func body(content: Content) -> some View {
        content
            .environmentObject(env)
            .environmentObject(env.avatars)
            .preferredColorScheme(appearance.colorScheme)
            // the accent is a trait (AppAccent), so every colour drawn from it follows a new pick at once
            .environment(\.appAccent, accent)
            .tint(SharedStyle.Colors.Elements.active)
            .modifier(MacIdiomControls())
            .modifier(TextScaleBody())
    }
}
