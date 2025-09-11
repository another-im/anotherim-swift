import SwiftUI

struct SetNicknameScreen: View {
    @Environment(\.router) var router

    @FocusState private var focus: Field?
    
    @State private var nickname: String = ""

    enum Field {
        case nickname
    }

    var body: some View {
        VStack(spacing: UIConstants.defaultSpacing) {
            SharedInputView(
                header: L10n.Profile.Nickname.header
            ) {
                UniversalInputCollection.TextField(
                    prompt: L10n.Profile.Nickname.set,
                    text: $nickname,
                    focus: $focus,
                    fieldType: .nickname,
                    contentType: .username,
                    keyboardType: .default,
                    submitLabel: .done
                ) {}
            }

            Text(L10n.Profile.Nickname.requirements)
                .font(.body3)
                .foregroundStyle(Color.Material.Text.sub)
                .multilineTextAlignment(.leading)
        }
        .padding(UIConstants.defaultPadding)
        .navigationBarBackButtonHidden()
        .navigationTitle(L10n.Profile.Nickname.header)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(L10n.Global.cancel) {
                    router.dismissScreen()
                }
                .foregroundStyle(Color.Material.Elements.active)
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button(L10n.Global.save) {
                    router.dismissScreen()
                }
                .foregroundStyle(Color.Material.Elements.active)
                .disabled(nickname.isEmpty)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}
