import SwiftUI

@MainActor
final class AppEnv: ObservableObject {
    @Published private(set) var rootState: RootState = .loading

    let some = "Test"
}

extension AppEnv {
    static func makeDefault() -> AppEnv {
        AppEnv()
    }

    func bootstrap() async {}
}
