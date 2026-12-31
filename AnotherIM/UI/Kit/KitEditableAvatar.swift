import PhotosUI
import SwiftUI

struct KitEditableAvatar: View {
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
        // the picture alone while it cannot be changed: a disabled button would grey it
        Group {
            if isEnabled, !isUpdating {
                avatarControl
            } else {
                avatarLabel
            }
        }
        .photosPicker(
            isPresented: $showsPicker,
            selection: $selection,
            matching: .images
        )
    }
}

private extension KitEditableAvatar {
    @ViewBuilder
    var avatarControl: some View {
        if hasAvatar {
            KitMenuButton(entries: {
                [
                    .item(KitMenuItem(id: "set", title: String(localized: .settingsProfileSetAvatar), systemImage: "photo") { showsPicker = true }),
                    .separator("clear"),
                    .item(KitMenuItem(id: "clear", title: String(localized: .settingsProfileClearAvatar), systemImage: "trash", role: .destructive, action: clearAction))
                ]
            }, label: {
                avatarLabel
            })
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
                .opacity(isEnabled ? 1 : 0.6)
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
        .shadow(.raised)
    }
}
