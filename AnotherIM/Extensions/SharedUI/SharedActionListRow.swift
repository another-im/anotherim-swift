import SwiftUI

enum SharedActionListRowControlType {
    case none
    case switcher(isOn: Binding<Bool>)
}

struct SharedActionListRow: View {
    let iconType: SharedListRowIconType
    let text: String
    let controlType: SharedActionListRowControlType

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: UIConstants.Spacing.default) {
                // Icon
                SharedAvatarView(
                    iconType: iconType,
                    iconSize: .medium
                )

                // Text
                Text(text)
                    .foregroundStyle(Color.Material.Text.main)
                    .font(.body2)
                    .lineLimit(1)

                Spacer()

                // If control is needed
                SharedControlView(
                    controlType: controlType
                )
            }
            .padding(.horizontal, UIConstants.Padding.default)
            .padding(.vertical, UIConstants.Padding.small)

            Rectangle()
                .frame(maxWidth: .infinity)
                .frame(height: 1)
                .foregroundStyle(Color.Material.Background.dark)
        }
        .listRowInsets(.zero)
        .listRowSeparator(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.Material.Background.light)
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
                .toggleStyle(SwitchToggleStyle(tint: .Material.Elements.active))
                .frame(width: 49, height: 31)
        }
    }
}
