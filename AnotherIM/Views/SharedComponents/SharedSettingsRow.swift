import SwiftUI

struct SettingsRow<LeadingItem: View, TrailingItem: View>: View {
    @Environment(\.router) var router

    let leadingItem: LeadingItem
    let title: String
    let role: SettingsRowRole
    let trailingItem: TrailingItem
    var action: (() -> Void)?

    init(
        @ViewBuilder leadingItem: () -> LeadingItem,
        title: String,
        role: SettingsRowRole = .normal,
        @ViewBuilder trailingItem: () -> TrailingItem,
        action: (() -> Void)? = nil
    ) {
        self.leadingItem = leadingItem()
        self.title = title
        self.role = role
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
                    .foregroundStyle(role.textColor)

                Spacer()

                trailingItem
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .environment(\.settingsRowRole, role)
    }
}

struct SettingsItemSystemIcon: View {
    @Environment(\.settingsRowRole) private var role

    let iconName: String

    var body: some View {
        Image(systemName: iconName)
            .font(.head2semibold)
            .foregroundStyle(role.iconColor)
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
        role: SettingsRowRole = .normal,
        actionIconType: SettingsAccessoryItem.ActionIconType = .none,
        action: (() -> Void)? = nil
    ) {
        self.init(
            leadingItem: { SettingsItemSystemIcon(iconName: iconName) },
            title: title,
            role: role,
            trailingItem: { SettingsAccessoryItem(type: actionIconType) },
            action: action
        )
    }
}

// MARK: - Role

enum SettingsRowRole {
    case normal
    case destructive

    var textColor: Color {
        switch self {
        case .normal:
            Color.Material.Text.main

        case .destructive:
            Color.Rainbow.red800
        }
    }

    var iconColor: Color {
        switch self {
        case .normal:
            Color.Material.Shape.black

        case .destructive:
            Color.Rainbow.red800
        }
    }
}

private struct SettingsRowRoleKey: EnvironmentKey {
    static let defaultValue: SettingsRowRole = .normal
}

extension EnvironmentValues {
    var settingsRowRole: SettingsRowRole {
        get { self[SettingsRowRoleKey.self] }
        set { self[SettingsRowRoleKey.self] = newValue }
    }
}
