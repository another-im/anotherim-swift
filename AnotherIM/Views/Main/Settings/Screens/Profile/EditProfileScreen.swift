import SwiftUI
import SwiftfulRouting

struct EditProfileScreen: View {
    @Environment(\.router) var router

    @State private var hasUsername: Bool = true

    var body: some View {
        // Content
        Form {
            Group {
                // Avatar
                Section {
                    SetPhotoView(
                        buttonTitle: L10n.Profile.SetPhoto.button
                    )
                }
                .listRowBackground(Color.clear)

                // Username
                Section {
                    SharedListAttributedRow(
                        iconName: "at",
                        title: L10n.Profile.Nickname.header,
                        actionIconType: .app
                    ) {
                        router.showResizableSheet(
                            sheetDetents: [.fraction(0.3)],
                            selection: nil,
                            showDragIndicator: true
                        ) { _ in
                            SetNicknameScreen()
                        }
                    }
                } footer: {
                    Text(L10n.Profile.Nickname.footer)
                }

                // QR Code
                Section(
                    isExpanded: $hasUsername
                ) {
                    SharedListAttributedRow(
                        iconName: "qrcode",
                        title: L10n.Profile.Nickname.qr,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            QRCodeScreen()
                        }
                    }
                } header: {
                    EmptyView()
                }
            }

            // Quit actions
            Section {
                SharedListAttributedRow(
                    iconName: "figure.walk.departure",
                    title: L10n.Profile.Logout.button
                ) {
                    router.showAlert(
                        .alert,
                        title: L10n.Global.sure,
                        subtitle: L10n.Profile.Logout.alert
                    ) {
                        Button(L10n.Profile.Logout.button, role: .destructive) {}

                        Button(L10n.Global.cancel, role: .cancel) {}
                    }
                }

                SharedListAttributedRow(
                    iconName: "xmark.square",
                    title: L10n.Profile.Delete.button,
                    role: .destructive
                ) {
                    router.showAlert(
                        .alert,
                        title: L10n.Global.sure,
                        subtitle: L10n.Profile.Delete.alert
                    ) {
                        Button(L10n.Profile.Delete.button, role: .destructive) {}

                        Button(L10n.Global.cancel, role: .cancel) {}
                    }
                }
            }
        }
        .navigationBarBackButtonHidden()
        .navigationTitle(L10n.Settings.Profile.edit)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left"),
            ) {
                router.dismissScreen()
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}
