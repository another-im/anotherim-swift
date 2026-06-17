import another_xmpp
import SwiftUI

struct AddContactScreen: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Field?
    @StateObject private var viewModel: AddContactViewModel

    init(viewModel: AddContactViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack(spacing: 32) {
            Text(L10n.Contacts.Add.explanation)
                .font(.body3)
                .foregroundStyle(Color.Material.Text.sub)
                .multilineTextAlignment(.center)
                .padding(.top, UIConstants.defaultPadding)

            VStack(spacing: UIConstants.inputExternalPadding) {
                accountPicker

                AuthInputField(
                    header: L10n.Contacts.Add.newContactLabel,
                    prompt: L10n.Contacts.Add.newContactPrompt,
                    text: $viewModel.contactText,
                    focus: $focus,
                    field: .contact,
                    contentType: .emailAddress,
                    keyboardType: .emailAddress,
                    submitLabel: .done,
                    isSecure: false
                ) {
                    focus = nil
                    Task {
                        await save()
                    }
                }
            }

            Button {
                focus = nil
                Task {
                    await save()
                }
            } label: {
                Text(L10n.Global.save)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!viewModel.isInputValid)

            Spacer()
        }
        .padding(.horizontal, UIConstants.defaultPadding)
        .navigationTitle(L10n.Contacts.Add.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.icon)
                        .padding(6)
                        .contentShape(Circle())
                }
            }
        }
        .disabled(viewModel.isLoading)
        .opacity(viewModel.isLoading ? 0.55 : 1)
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .contentShape(Rectangle())
        .onTapGesture {
            focus = nil
        }
        .alert(
            L10n.Global.error,
            isPresented: Binding(
                get: { viewModel.errorText != nil },
                set: { isPresented in
                    if !isPresented {
                        viewModel.errorText = nil
                    }
                }
            )
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        } message: {
            Text(viewModel.errorText ?? "")
        }
        .onAppear {
            focus = .contact
        }
    }

    @ViewBuilder
    private var accountPicker: some View {
        if viewModel.clientEntries.count > 1 {
            VStack(spacing: UIConstants.inputPadding) {
                HStack(spacing: 0) {
                    Text(L10n.Contacts.Add.useAccountLabel)
                        .font(.body2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                    Spacer()
                }

                Picker(L10n.Contacts.Add.useAccountPrompt, selection: $viewModel.selectedOwner) {
                    ForEach(viewModel.clientEntries, id: \.owner) { entry in
                        Text(entry.owner.rawValue)
                            .tag(entry.owner as BareJID?)
                    }
                }
                .pickerStyle(.menu)
                .padding(.horizontal, UIConstants.inputPadding)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                        .foregroundStyle(Color.Material.Background.dark)
                    RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                        .stroke(Color.Material.Shape.lightBorder)
                }
            }
        }
    }

    private func save() async {
        if await viewModel.save() {
            dismiss()
        }
    }
}

private extension AddContactScreen {
    enum Field: Hashable {
        case contact
    }
}
