import another_xmpp_swift
import SwiftUI

struct ContactsScreen: View {
    @Environment(\.router) var router

    @State private var activeAccounts: Int = 0
    @State private var rosterItems: [another_xmpp_swift.RosterItem] = []
    @State private var changingStep: RosterState.ChangingStep = .idle

    var body: some View {
        ZStack {
            // Background color
            Color.Material.Background.light
                .ignoresSafeArea()

            // Content
            VStack(spacing: 0) {
                // Header
                SharedNavigationBar(
                    centerText: .init(text: L10n.Contacts.title),
                    rightButton: .init(
                        image: Image(systemName: "plus"),
                        action: {
                            router.showScreen(.fullScreenCover) { _ in
                                AddContactOrChannelScreen()
                            }
                        }
                    )
                )

                // Contacts list
                if !rosterItems.isEmpty {
                    List {
                        ForEach(elements.indices, id: \.self) { index in
                            let element = elements[index]
                            if let item = element as? RosterItem {
                                ContactsScreenRow(item: item)
                            } else if let bareJid = element as? String {
                                SharedSectionTitle(text: bareJid)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .background(Color.Material.Background.light)
                    .skeleton { changingStep == .inProgress }
                } else {
                    Spacer()
                }
            }
        }
        .onChange(of: changingStep) { _, new in
            if new == .failure {
                router.showAlert(
                    .alert,
                    title: L10n.Global.Error.title,
                    subtitle: L10n.Contacts.Performing.error
                ) {
                    Button(L10n.Global.ok, role: .cancel) {
                        Task {
                            await appStore.send(.roster(.resetStep))
                        }
                    }
                }
            } else if new == .done {
                Task {
                    await appStore.send(.roster(.resetStep))
                }
            }
        }
        .task {
            for await state in await appStore.stateStream() {
                activeAccounts = state.accounts.list.filter { $0.isActive }.count
                rosterItems = state.roster.items
                changingStep = state.roster.changeStep
            }
        }
    }

    private var elements: [Any] {
        if activeAccounts == 1 {
            return rosterItems
        } else {
            var result: [Any] = []
            for item in rosterItems {
                if result.isEmpty {
                    result.append(item.owner)
                } else if let last = result.last as? RosterItem, last.owner != item.owner {
                    result.append(item.owner)
                }
                result.append(item)
            }
            return result
        }
    }
}

private struct ContactsScreenRow: View {
    @Environment(\.router) var router

    var item: RosterItem
    var name: String {
        item.name ?? (item.jid ?? item.id)
    }

    var body: some View {
        SharedListRow(
            iconType: .charCircle(name.firstLetter),
            text: name,
            controlType: .none
        )
        .onTapGesture {
            startChat()
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                showDeleteAlert()
            } label: {
                Label("", systemImage: "trash")
            }
            .tint(Color.red)
        }
        .contextMenu {
            Button(L10n.Contacts.sendMessage, systemImage: "message") {
                startChat()
            }
            Divider()

            Button(L10n.Contacts.editContact) {
                print("Edit contact")
            }

            Button(L10n.Contacts.selectContact) {
                print("Select contact")
            }

            Divider()
            Button(L10n.Contacts.deleteContact, systemImage: "trash", role: .destructive) {
                showDeleteAlert()
            }
        }
    }

    private func showDeleteAlert() {
        router.showAlert(.alert, title: L10n.Contacts.deleteContact, subtitle: L10n.Contacts.Delete.message, alert: {
            Button(role: .cancel) {} label: {
                Text(L10n.Global.cancel)
            }
            Button(role: .destructive) {
                guard let jid = item.jid else { return }
                Task.detached {
                    await appStore.send(.roster(.removeContact(owner: item.owner, jid: jid)))
                }
            } label: {
                Text(L10n.Global.ok)
            }
        })
    }

    private func startChat() {
        // Task {
        //     guard let jid = item.jid else { return }
        //     await store.dispatch(action: .chatAction(.openChatWith(owner: item.owner, participant: jid)))
        //     router.showScreen(.push) { _ in
        //         ConversationScreen()
        //             .navigationBarHidden(true)
        //     }
        // }
    }
}
