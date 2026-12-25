import Foundation

/// Where LocalNotices reads and keeps what was told of (`AppToldMirror`).
struct ToldKeeper {
    /// what the notification service extension noted of the pushes it showed
    var pushed: @MainActor () -> AppToldMirror
    var load: @MainActor () -> AppToldMirror
    var save: @MainActor (AppToldMirror) -> Void
    /// an account removed: its chats go from the extension's note too
    var forgetPushed: @MainActor (_ account: String) -> Void
    var erase: @MainActor () -> Void

    /// nothing outlives the process: the tests', and a preview's
    static let memory = ToldKeeper(pushed: { AppToldMirror() }, load: { AppToldMirror() }, save: { _ in }, forgetPushed: { _ in }, erase: {})

    /// the two files in the app-group container
    static let files = ToldKeeper(
        pushed: { AppToldMirror.load(.push) },
        load: { AppToldMirror.load(.app) },
        save: { try? $0.save(.app) },
        forgetPushed: { account in
            var pushed = AppToldMirror.load(.push)
            pushed.forget(account: account)
            try? pushed.save(.push)
        },
        erase: { AppToldMirror.erase() }
    )
}
