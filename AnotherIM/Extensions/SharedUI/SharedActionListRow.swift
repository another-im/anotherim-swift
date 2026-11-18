import SwiftUI

enum SharedActionListRowControlType {
    case none
    case switcher(isOn: Binding<Bool>)
}

struct SharedActionListRow<IconOverlay: View, BottomBlock: View>: View {
    let iconType: SharedListRowIconType
    let text: String
    let avatarLetterSource: String?
    let isTextPlaceholder: Bool
    /// The picture in grey: an account that is off.
    let isIconGrey: Bool
    let controlType: SharedActionListRowControlType
    let action: (() -> Void)?
    @ViewBuilder let iconOverlay: IconOverlay
    @ViewBuilder let subBlock: BottomBlock

    init(
        iconType: SharedListRowIconType,
        text: String,
        avatarLetterSource: String? = nil,
        isTextPlaceholder: Bool,
        isIconGrey: Bool = false,
        controlType: SharedActionListRowControlType,
        action: (() -> Void)? = nil,
        @ViewBuilder iconOverlay: () -> IconOverlay,
        @ViewBuilder subBlock: () -> BottomBlock
    ) {
        self.iconType = iconType
        self.text = text
        self.avatarLetterSource = avatarLetterSource
        self.isTextPlaceholder = isTextPlaceholder
        self.isIconGrey = isIconGrey
        self.controlType = controlType
        self.action = action
        self.iconOverlay = iconOverlay()
        self.subBlock = subBlock()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: SharedStyle.Spacing.default) {
                if let action {
                    Button(action: action) {
                        leadingContent
                    }
                    .buttonStyle(.plain)
                } else {
                    leadingContent
                }

                SharedControlView(controlType: controlType)
            }
            .padding(.horizontal, SharedStyle.Padding.default)
            .padding(.vertical, SharedStyle.Padding.small)

            Rectangle()
                .frame(maxWidth: .infinity)
                .frame(height: 1)
                .foregroundStyle(SharedStyle.Colors.Background.dark)
        }
        .listRowInsets(.zero)
        .listRowSeparator(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SharedStyle.Colors.Background.light)
    }

    private var leadingContent: some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            SharedAvatarView(
                iconType: iconType,
                iconSize: .medium,
                letterSource: avatarLetterSource
            )
            .grayscale(isIconGrey ? 1 : 0)
            .opacity(isIconGrey ? 0.6 : 1)
            .overlay(alignment: .bottomTrailing) {
                iconOverlay
            }

            VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                Text(text)
                    .foregroundStyle(
                        isTextPlaceholder
                            ? SharedStyle.Colors.Text.placeholder
                            : SharedStyle.Colors.Text.main
                    )
                    .font(SharedStyle.Fonts.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)

                subBlock
            }

            Spacer()
        }
        .contentShape(Rectangle())
    }
}

private struct SharedControlView: View {
    let controlType: SharedActionListRowControlType

    var body: some View {
        switch controlType {
        case .none:
            Rectangle()
                .fill(Color.clear)
                .frame(width: 0.1, height: 44)

        case .switcher(let isOn):
            Toggle("", isOn: isOn)
                .toggleStyle(SwitchToggleStyle(tint: SharedStyle.Colors.Elements.active))
                .frame(width: 49, height: 31)
        }
    }
}
