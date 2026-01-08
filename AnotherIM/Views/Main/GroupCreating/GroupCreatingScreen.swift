import SwiftUI
import another_xmpp_swift

struct GroupCreatingScreen: View {
    @Environment(\.router) var router

    @FocusState private var focus: Field?

    @State private var groupName: String = ""
    @State private var userNickname: String = ""

    enum Field {
        case groupName
        case userNickname
    }

    @State private var chosenContacts: Set<RosterItem> = []

    var body: some View {
        List {
            // Avatar
            Section {
                SetPhotoView(
                    buttonTitle: L10n.GroupCreate.Avatar.button
                )
            }
            .listRowBackground(Color.clear)

            // Name
            SharedInputView(
                header: L10n.GroupCreate.GroupName.title
            ) {
                UniversalInputCollection.TextField(
                    prompt: L10n.GroupCreate.GroupName.placeholder,
                    text: $groupName,
                    focus: $focus,
                    fieldType: .groupName,
                    contentType: .username,
                    keyboardType: .default,
                    submitLabel: .done
                ) {
                    focus = .userNickname
                }
            }

            // Nickname
            SharedInputView(
                header: L10n.GroupCreate.Nickname.title,
                info: L10n.GroupCreate.Nickname.info
            ) {
                UniversalInputCollection.TextField(
                    prompt: L10n.GroupCreate.Nickname.placeholder,
                    text: $userNickname,
                    focus: $focus,
                    fieldType: .userNickname,
                    contentType: .username,
                    keyboardType: .default,
                    submitLabel: .done
                ) {
                    focus = nil
                }
            }

            // Members
            Section(
                header: Text(L10n.GroupCreate.Members.header)
            ) {
                ForEach(
                    chosenContacts.sorted(by: { $0.jid < $1.jid }),
                    id: \.id
                ) { contact in
                    GroupContactView(
                        contact: contact
                    )
                }
                .onDelete { indexSet in
                    indexSet
                        .map { Array(chosenContacts)[$0] }
                        .forEach { chosenContacts.remove($0) }
                }

                SharedListAttributedRow(
                    iconName: "person.2.badge.plus.fill",
                    title: L10n.GroupCreate.Members.invite,
                    actionIconType: .add
                ) {
                    router.showScreen(.sheet) { _ in
                        GroupCreatingInviteScreen(
                            chosenContacts: $chosenContacts
                        )
                    }
                }
            }
        }
        .background(Color.Material.Background.dark)
        .navigationTitle(L10n.GroupCreate.header)
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(L10n.Global.cancel) {
                    router.dismissScreen()
                }
                .foregroundStyle(Color.Material.Elements.active)
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button(L10n.GroupCreate.create) {
                    router.dismissScreen()
                }
                .foregroundStyle(Color.Material.Elements.active)
                .disabled(groupName.isEmpty)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}
