import SwiftfulRouting
import SwiftUI

/// The blocked contacts of one account (NOTIFY.md §4): the JIDs with an
/// Unblock per row, Unblock all, and the unsupported note on a server
/// without XEP-0191. The app's `BlockingStore` keeps it live on `blocking Changed`;
/// an entry is shown as the server lists it, a full JID or a domain too.
struct BlockedContactsScreen: View {
    @Environment(\.router) private var router
    @ObservedObject private var blocking: BlockingStore
    private let account: BareJID

    init(appEnv: AppEnvironment, account: BareJID) {
        _blocking = ObservedObject(wrappedValue: appEnv.blocking)
        self.account = account
    }

    var body: some View {
        Form {
            blockingSection
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .settingsAccountBlockingHeader),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .task {
            await blocking.load(account: account)
        }
        .alert(
            .globalError,
            isPresented: Binding(
                get: { blocking.errorMessage != nil },
                set: { if !$0 { blocking.errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(blocking.errorMessage ?? "")
        }
    }
}

private extension BlockedContactsScreen {
    var blockingSection: some View {
        SharedSection {
            if blocking.isLoaded(account: account) {
                if blocking.supported(account: account) {
                    blockedContacts(blocking.blocked(account: account))
                } else {
                    Text(.settingsAccountBlockingUnsupported)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            } else if blocking.isLoading(account: account) {
                ProgressView(.settingsAccountBlockingLoading)
            } else {
                Text(.settingsAccountBlockingUnavailable)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }

            Button(.settingsAccountBlockingRefresh) {
                Task {
                    await blocking.load(account: account)
                }
            }
            .disabled(blocking.isLoading(account: account))
        }
    }

    @ViewBuilder
    func blockedContacts(_ jids: [String]) -> some View {
        if jids.isEmpty {
            Text(.settingsAccountBlockingEmpty)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        } else {
            ForEach(jids, id: \.self) { jid in
                HStack {
                    Text(jid)
                    Spacer()
                    Button(.settingsAccountBlockingUnblock) {
                        Task {
                            await blocking.unblock(jid: jid, account: account)
                        }
                    }
                }
            }

            Button(.settingsAccountBlockingUnblockAll, role: .destructive) {
                Task {
                    await blocking.unblockAll(account: account)
                }
            }
        }
    }
}
