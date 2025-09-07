import SwiftUI

struct SettingsRow<LeadingItem: View, TrailingItem: View>: View {
    @Environment(\.router) var router

    let leadingItem: LeadingItem
    let title: String
    let trailingItem: TrailingItem
    var action: (() -> Void)?

    init(
        @ViewBuilder leadingItem: () -> LeadingItem,
        title: String,
        @ViewBuilder trailingItem: () -> TrailingItem,
        action: (() -> Void)? = nil
    ) {
        self.leadingItem = leadingItem()
        self.title = title
        self.trailingItem = trailingItem()
        self.action = action
    }

    var body: some View {
        Button {
            action?()
        } label: {
            HStack(spacing: UIConstants.defaultSpacing) {
                leadingItem

                Text(title)
                    .foregroundStyle(Color.Material.Text.main)

                Spacer()

                trailingItem
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SettingsItemSystemIcon: View {
    let iconName: String

    var body: some View {
        Image(systemName: iconName)
            .font(.head2semibold)
            .foregroundStyle(Color.Material.Shape.black)
            .symbolRenderingMode(.hierarchical)
            .frame(width: 24, height: 24, alignment: .center)
    }
}

struct SettingsAccessoryItem: View {
    let type: ActionIconType

    enum ActionIconType {
        case outside
        case app
        case none

        var image: Image? {
            switch self {
            case .outside:
                Image(systemName: "arrow.up.forward")

            case .app:
                Image(systemName: "chevron.right")

            case .none:
                nil
            }
        }
    }

    var body: some View {
        if let icon = type.image {
            icon
                .font(.body2)
                .foregroundStyle(Color.Material.Shape.separator)
        }
    }
}

extension SettingsRow where LeadingItem == SettingsItemSystemIcon, TrailingItem == SettingsAccessoryItem {
    init(
        iconName: String,
        title: String,
        actionIconType: SettingsAccessoryItem.ActionIconType = .none,
        action: (() -> Void)? = nil
    ) {
        self.init(
            leadingItem: { SettingsItemSystemIcon(iconName: iconName) },
            title: title,
            trailingItem: { SettingsAccessoryItem(type: actionIconType) },
            action: action
        )
    }
}
