import PhotosUI
import SwiftUI

struct SharedEditableAvatarView: View {
    let iconType: SharedListRowIconType
    let hasAvatar: Bool
    let isEnabled: Bool
    let isUpdating: Bool
    @Binding var selection: PhotosPickerItem?
    let clearAction: () -> Void

    @State private var showsPicker = false

    var body: some View {
        avatarControl
            .disabled(!isEnabled || isUpdating)
            .opacity(isEnabled ? 1 : 0.6)
            .photosPicker(
                isPresented: $showsPicker,
                selection: $selection,
                matching: .images
            )
    }
}

private extension SharedEditableAvatarView {
    @ViewBuilder
    var avatarControl: some View {
        if hasAvatar {
            Menu {
                Button {
                    showsPicker = true
                } label: {
                    Label(L10n.Settings.Profile.setAvatar, systemImage: "photo")
                }

                Divider()

                Button(role: .destructive) {
                    clearAction()
                } label: {
                    Label(L10n.Settings.Profile.clearAvatar, systemImage: "trash")
                }
            } label: {
                avatarLabel
            }
        } else {
            Button {
                showsPicker = true
            } label: {
                avatarLabel
            }
            .buttonStyle(.plain)
        }
    }

    var avatarLabel: some View {
        SharedAvatarView(
            iconType: iconType,
            iconSize: .large
        )
        .overlay(alignment: .bottomTrailing) {
            editBadge
        }
    }

    var editBadge: some View {
        ZStack {
            Circle()
                .fill(Color.Material.Background.light)

            if isUpdating {
                ProgressView()
            } else {
                Image(systemName: "camera.fill")
                    .font(.body4)
                    .foregroundStyle(Color.Material.Elements.active)
            }
        }
        .frame(
            width: SharedListRowIconSize.extraSmall.size,
            height: SharedListRowIconSize.extraSmall.size
        )
        .overlay {
            Circle()
                .stroke(Color.Material.Shape.lightBorder, lineWidth: 1)
        }
        .lightShadow()
    }
}
