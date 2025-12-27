import SwiftUI

struct ManageAccountsScreen: View {
    @Environment(\.router) var router

    @State private var accounts: [Account] = []

    var body: some View {
        VStack {
            // Content
            Form {
                Group {
                    Section {
                        ForEach($accounts, id: \.self) { account in
                            AccountRowView(account: account)
                        }

                        SharedListAttributedRow(
                            iconName: "plus",
                            title: L10n.Settings.Accounts.new
                        ) {
                            router.showAlert(
                                .confirmationDialog,
                                title: L10n.Global.choose
                            ) {
                                addAccountSelector
                            }
                        }
                    }
                }
            }
        }
        .navigationBarBackButtonHidden()
        .navigationTitle(L10n.Settings.Accounts.header)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .task {
            for await state in await appStore.stateStream() {
                accounts = state.accounts.list
            }
        }
    }

    @ViewBuilder private var addAccountSelector: some View {
        Button {
            router.showScreen(.fullScreenCover) { _ in
                LoginScreen()
            }
        } label: {
            Text(L10n.Settings.Accounts.Actions.login)
        }

        Button {
            router.showScreen(.fullScreenCover) { _ in
                RegistrationScreen()
            }
        } label: {
            Text(L10n.Settings.Accounts.Actions.register)
        }

        Button(role: .cancel) {} label: {
            Text(L10n.Global.cancel)
        }
    }
}

private struct AccountRowView: View {
    @Environment(\.router) var router

    @Binding var account: Account

    @State private var showDisableAlert: Bool = false

    var body: some View {
        SharedListAttributedRow(
            leadingItem: {
                SharedAvatarView(
                    iconType: .charCircle(account.bareJidStr),
                    iconSize: .extraSmall
                )
            },
            title: account.bareJidStr,
            trailingItem: {
                SharedToggle(
                    isOn: .init(
                        get: { account.isActive },
                        set: { newValue in
                            if !newValue, account.isSelected {
                                showDisableAlert = true
                            } else {
                                changeAccountAvaliability(isActive: newValue)
                            }
                        }
                    )
                )
            }
        )
        .onChange(of: showDisableAlert) { _, newValue in
            guard newValue else { return }

            router.showAlert(
                .alert,
                title: L10n.Global.sure,
                subtitle: L10n.Settings.Accounts.Actions.Alert.warning
            ) {
                Button(L10n.Settings.Accounts.Actions.Alert.disable, role: .destructive) {
                    changeAccountAvaliability(isActive: false)
                }

                Button(L10n.Global.cancel, role: .cancel) {}
            }
        }
    }

    private func changeAccountAvaliability(isActive: Bool) {
        Task {
            await appStore.send(.accounts(.changeAvailability(jid: account.bareJidStr, isActive: isActive)))
        }
    }
}
