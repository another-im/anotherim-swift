import SwiftUI

extension AppEnvironment {
    /// Ask about an account signed in here that has not been answered for. One question at a time: called as the
    /// sign-in's sheet or another of the root's questions has gone, and as the tabs come up.
    func askFolderSync() async {
        guard let api = try? api(), (try? await api.readFolders()) != nil else { return }
        guard rootState == .main, folderSyncQuestion == nil, pendingCertificate == nil, pendingOMEMOPrompt == nil, ownVerify.shown == nil else { return }
        folderSyncQuestion = accounts.map(\.bareJID).first { api.sync.foldersApart($0.rawValue) == .asked }
    }

    func answerFolderSync(_ account: BareJID, on isOn: Bool) async {
        folderSyncQuestion = nil
        do {
            try await xmppRuntime().setFoldersSync(account, on: isOn)
        } catch {
            logger.log("[folders]", .warn, "folders not synced with a new account", error: error)
        }
    }
}

/// "Sync folders with this account?", over the whole window: nothing was written to the account or read from it yet.
struct FolderSyncQuestion: ViewModifier {
    @ObservedObject var env: AppEnvironment

    func body(content: Content) -> some View {
        content.alert(
            String(localized: "Folder.sync.question", defaultValue: "Sync folders with this account?"),
            isPresented: Binding(get: { env.rootState == .main && env.folderSyncQuestion != nil }, set: { _ in }),
            presenting: env.folderSyncQuestion
        ) { account in
            Button(String(localized: "Folder.sync.no", defaultValue: "Don't sync"), role: .cancel) { answer(account, false) }
            Button(String(localized: "Folder.sync.yes", defaultValue: "Sync")) { answer(account, true) }
                .keyboardShortcut(.defaultAction)
        } message: { account in
            Text(String(
                localized: "Folder.sync.message",
                defaultValue: "Your folders will be on every device of \(account.rawValue), and its folders here. You can change this in the account's settings"
            ))
        }
    }

    private func answer(_ account: BareJID, _ isOn: Bool) {
        Task { await env.answerFolderSync(account, on: isOn) }
    }
}
