import SwiftUI

struct SetUsernameScreen: View {
    @Environment(\.router) var router

    @FocusState private var focus: Field?
    
    @State private var username: String = ""

    enum Field {
        case username
    }

    var body: some View {
        VStack(spacing: UIConstants.defaultSpacing) {
            SharedInputView(
                header: L10n.Profile.Username.header
            ) {
                UniversalInputCollection.TextField(
                    prompt: L10n.Profile.Username.set,
                    text: $username,
                    focus: $focus,
                    fieldType: .username,
                    contentType: .username,
                    keyboardType: .default,
                    submitLabel: .done
                ) {}
            }

            Text(L10n.Profile.Username.requirements)
                .font(.body3)
                .foregroundStyle(Color.Material.Text.sub)
                .multilineTextAlignment(.leading)
        }
        .padding(UIConstants.defaultPadding)
        .navigationBarBackButtonHidden()
        .navigationTitle(L10n.Profile.Username.header)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(L10n.Global.cancel) {
                    router.dismissScreen()
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button(L10n.Global.save) {
                    router.dismissScreen()
                }
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}
