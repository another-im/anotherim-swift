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
                    SettingsRow(
                        iconName: "at",
                        title: L10n.Profile.Username.header,
                        actionIconType: .app
                    ) {
                        router.showResizableSheet(
                            sheetDetents: [.fraction(0.3)],
                            selection: nil,
                            showDragIndicator: true
                        ) { _ in
                            SetUsernameScreen()
                        }
                    }
                } footer: {
                    Text(L10n.Profile.Username.footer)
                }

                // QR Code
                Section(
                    isExpanded: $hasUsername
                ) {
                    SettingsRow(
                        iconName: "qrcode",
                        title: L10n.Profile.Username.qr,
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
        .toolbarBackground(Color.Material.Background.dark, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}

private struct EditAvatarView: View {
    @Environment(\.router) var router

    @State private var showPhotoPicker: Bool = false
    @State private var avatarItem: PhotosPickerItem?
    @State private var chosenImage: UIImage?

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

        Button(
            role: .destructive
        ) {
            chosenImage = nil
        } label: {
            Text(L10n.Profile.SetPhoto.Remove.button)
        }

        Button(role: .cancel) {} label: {
            Text(L10n.Global.cancel)
        }
    }
}
