import SwiftUI
import PhotosUI

struct SetPhotoView: View {
    @Environment(\.router) var router

    let buttonTitle: String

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
                    Text(buttonTitle)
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
