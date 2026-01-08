import SwiftUI

struct GroupJoinSheet: View {
    @Environment(\.router) var router

    @State private var userNickname: String = ""

    @FocusState private var focus: Field?

    enum Field {
        case userNickname
    }

    var body: some View {
        VStack(spacing: UIConstants.bigSpacing) {
            // Group Info
            VStack(spacing: UIConstants.defaultSpacing) {
                SharedAvatarView(
                    iconType: .charCircle("G"),
                    iconSize: .large
                )

                VStack(spacing: UIConstants.mediumSpacing) {
                    Text("Group Name")
                        .font(.head2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .multilineTextAlignment(.center)

                    Text(L10n.GroupInvite.Join.members(10))
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                }
            }

            // Nickname
            SharedInputView(
                header: L10n.GroupInvite.Nickname.title,
                info: L10n.GroupInvite.Nickname.info
            ) {
                UniversalInputCollection.TextField(
                    prompt: L10n.GroupInvite.Nickname.placeholder,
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

            // Join Button
            Button {
                router.dismissScreen()
            } label: {
                Text(L10n.GroupInvite.Join.button)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(userNickname.isEmpty)
        }
        .padding(UIConstants.defaultPadding)
        .background(Color.Material.Background.dark)
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    router.dismissScreen()
                } label: {
                    Image(systemName: "xmark")
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Elements.active)
                }
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}
