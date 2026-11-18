import PhotosUI
import SwiftUI

struct SharedEditableAvatarView: View {
    let iconType: SharedListRowIconType
    let iconSize: SharedListRowIconSize
    let letterSource: String?
    let hasAvatar: Bool
    let isEnabled: Bool
    let isUpdating: Bool
    @Binding var selection: PhotosPickerItem?
    let clearAction: () -> Void

    @State private var showsPicker = false

    init(
        iconType: SharedListRowIconType,
        hasAvatar: Bool,
        isEnabled: Bool,
        isUpdating: Bool,
        selection: Binding<PhotosPickerItem?>,
        iconSize: SharedListRowIconSize = .large,
        letterSource: String? = nil,
        clearAction: @escaping () -> Void
    ) {
        self.iconType = iconType
        self.iconSize = iconSize
        self.hasAvatar = hasAvatar
        self.isEnabled = isEnabled
        self.isUpdating = isUpdating
        _selection = selection
        self.letterSource = letterSource
        self.clearAction = clearAction
    }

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
                    Label(String(localized: .settingsProfileSetAvatar), systemImage: "photo")
                }

                Divider()

                Button(role: .destructive) {
                    clearAction()
                } label: {
                    Label(String(localized: .settingsProfileClearAvatar), systemImage: "trash")
                }
            } label: {
                avatarLabel
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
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
            iconSize: iconSize,
            letterSource: letterSource
        )
        .overlay(alignment: .bottomTrailing) {
            editBadge
        }
    }

    var editBadge: some View {
        ZStack {
            Circle()
                .fill(SharedStyle.Colors.Background.light)

            if isUpdating {
                ProgressView()
            } else {
                Image(systemName: "camera.fill")
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
        }
        .frame(
            width: SharedListRowIconSize.extraSmall.size,
            height: SharedListRowIconSize.extraSmall.size
        )
        .overlay {
            Circle()
                .stroke(SharedStyle.Colors.Shape.lightBorder, lineWidth: 1)
        }
        .lightShadow()
    }
}
