import Combine
import Observation
import SwiftUI

let appStore = makeStore()

@main
struct AnotherIMApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("AppAppearance") var appAppearance: AppAppearance = .system
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        // There's a bug on iOS 17 where sheet may not load with large title, even if modifiers are set, which causes some tests to fail
        // https://stackoverflow.com/questions/77253122/swiftui-navigationstack-title-loads-inline-instead-of-large-when-sheet-is-pres
        UINavigationBar.appearance().prefersLargeTitles = true
        UISearchBar.appearance().tintColor = UIColor(Color.Material.Elements.active)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        // appStore.send(.accounts(.reconnectAll))
                        break

                    case .inactive, .background:
                        fallthrough

                    @unknown default:
                        break
                    }
                }
                .preferredColorScheme(appAppearance.colorScheme)
        }
    }
}

// Adapter
class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Task {
        //     await appStore.send(.call(.initService))
        // }
        true
    }
}
