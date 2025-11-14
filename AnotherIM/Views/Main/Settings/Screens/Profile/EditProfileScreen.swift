import SwiftUI
import SwiftfulRouting
import PhotosUI

struct EditProfileScreen: View {
    @Environment(\.router) var router

    @State private var hasUsername: Bool = true

    var body: some View {
        // Content
        Form {
            Group {
                // Avatar
                Section {
                    EditAvatarView()
                }
                .listRowBackground(Color.clear)

                // Username
                Section {
                    SharedSettingsRow(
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
                    SharedSettingsRow(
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
                SharedSettingsRow(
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

                SharedSettingsRow(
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
            ToolbarItem(placement: .navigation) {
                SharedNavBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: { router.dismissScreen() }
                )
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}

private struct EditAvatarView: View {
    @Environment(\.router) var router

    @State private var showPhotoPicker: Bool = false
    @State private var avatarItem: PhotosPickerItem?
    @State private var chosenImage: UIImage?
    @State private var showDeleteAlert: Bool = false

    var body: some View {
        HStack {
            Spacer()

            VStack(spacing: UIConstants.defaultSpacing) {
                SharedAvatarView(
                    iconType: chosenImage.map { .image(Image(uiImage: $0), .clear) } ?? .charCircle("T"),
                    iconSize: .large
                )

                Button {
                    router.showAlert(
                        .confirmationDialog,
                        title: L10n.Global.choose
                    ) {
                        setAvatarSelector
                    }
                } label: {
                    Text(L10n.Profile.SetPhoto.button)
                }
                .buttonStyle(MicroButtonStyle())
            }

            Spacer()
        }
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $avatarItem,
            matching: .images,
            photoLibrary: .shared()
        )
        .task(id: avatarItem) {
            guard let avatarItem else { return }
            do {
                guard
                    let data = try await avatarItem.loadTransferable(type: Data.self),
                    let image = UIImage(data: data)
                else { return }
                chosenImage = image
            } catch {
                print("PhotosPicker load error:", error)
            }
        }
        .onChange(of: showDeleteAlert) { _, newValue in
            guard newValue else { return }
            router.showAlert(
                .alert,
                title: L10n.Global.sure,
                subtitle: L10n.Profile.SetPhoto.Remove.Alert.description
            ) {
                Button(L10n.Profile.SetPhoto.Remove.button, role: .destructive) {
                    chosenImage = nil
                }
            }
            showDeleteAlert = false
        }
    }

    @ViewBuilder private var setAvatarSelector: some View {
        Button {
            router.showScreen(.push) { _ in
                CameraPickerView { image in
                    chosenImage = image
                }
                .ignoresSafeArea()
            }
        } label: {
            Text(L10n.Profile.SetPhoto.camera)
        }

        Button {
            showPhotoPicker = true
        } label: {
            Text(L10n.Profile.SetPhoto.photo)
        }

        if chosenImage != nil {
            Button(
                role: .destructive
            ) {
                showDeleteAlert = true
            } label: {
                Text(L10n.Profile.SetPhoto.Remove.button)
            }
        }

        Button(role: .cancel) {} label: {
            Text(L10n.Global.cancel)
        }
    }
}
