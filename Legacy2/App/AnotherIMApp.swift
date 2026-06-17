import SwiftUI
import UIKit

@main
struct AnotherIMApp: App {
    @StateObject private var services = AppServices.makeDefault()

    init() {
        UINavigationBar.appearance().prefersLargeTitles = true
        UISearchBar.appearance().tintColor = UIColor(Color.Material.Elements.active)
    }

    var body: some Scene {
        WindowGroup {
            RootScreen()
                .environmentObject(services)
                .task {
                    await services.bootstrap()
                }
        }
    }
}
