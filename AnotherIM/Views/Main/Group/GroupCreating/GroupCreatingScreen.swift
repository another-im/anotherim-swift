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
                    buttonTitle: L10n.Group.Create.Avatar.button
                )
            }
            .listRowBackground(Color.clear)

            // Name
            SharedInputView(
                header: L10n.Group.Create.GroupName.title
            ) {
                UniversalInputCollection.TextField(
                    prompt: L10n.Group.Create.GroupName.placeholder,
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
                header: L10n.Group.Create.Nickname.title,
                info: L10n.Group.Create.Nickname.info
            ) {
                UniversalInputCollection.TextField(
                    prompt: L10n.Group.Create.Nickname.placeholder,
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
                header: Text(L10n.Group.Create.Members.header)
            ) {
                SharedListAttributedRow(
                    iconName: "person.2.badge.plus.fill",
                    title: L10n.Group.Create.Members.invite,
                    actionIconType: .add
                ) {
                    router.showScreen(.sheet) { _ in
                        MemberInviteScreen(
                            chosenContacts: $chosenContacts
                        )
                    }
                }
                .padding(4)

                ForEach(
                    chosenContacts.sorted(by: { $0.jid < $1.jid }),
                    id: \.id
                ) { contact in
                    GroupMemberRow(
                        contact: contact,
                        type: .invite
                    )
                }
                .onDelete { indexSet in
                    indexSet
                        .map { Array(chosenContacts)[$0] }
                        .forEach { chosenContacts.remove($0) }
                }
            }
        }
        .background(Color.Material.Background.dark)
        .navigationTitle(L10n.Group.Create.header)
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
                Button(L10n.Group.Create.create) {
                    router.dismissScreen()
                }
                .foregroundStyle(Color.Material.Elements.active)
                .disabled(groupName.isEmpty)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            for await state in await appStore.stateStream() {
              // TODO: add loading, errors handling
            }
        }
    }
}
