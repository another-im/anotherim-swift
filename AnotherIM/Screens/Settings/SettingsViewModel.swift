import another_xmpp
import Collections
import SwiftUI

enum SettingsScreenParent {
    case main
    case welcome
}

@MainActor final class SettingsViewModel: ObservableObject {
    @Published private(set) var some = "Some"
    @Published private(set) var owner: BareJID

    private let appEnv: AppEnvironment
    private let parent: SettingsScreenParent
    private var eventsTask: Task<Void, Never>?

    init(appEnv: AppEnvironment, from: SettingsScreenParent) {
        self.appEnv = appEnv
        parent = from
        // swiftlint:disable:next force_unwrapping
        owner = (try? BareJID("me@some.com"))!
    }

    deinit {
        eventsTask?.cancel()
    }

    func start() async {
        guard eventsTask == nil else { return }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }
}
