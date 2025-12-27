import SwiftUI

struct SharedListAttributedRow<LeadingItem: View, TrailingItem: View>: View {
    let leadingItem: LeadingItem
    let title: String
    let role: SharedListAtributedRowRole
    let trailingItem: TrailingItem
    var action: (() -> Void)?

    init(
        @ViewBuilder leadingItem: () -> LeadingItem,
        title: String,
        role: SharedListAtributedRowRole = .normal,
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

struct SharedSettingsItemSystemIcon: View {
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

struct SharedSettingsAccessoryItem: View {
    let type: ActionIconType

    enum ActionIconType {
        case outside
        case app
        case appWithWarning
        case add
        case none
    }

    var body: some View {
        Group {
            switch type {
            case .outside:
                Image(systemName: "arrow.up.forward")

            case .app:
                Image(systemName: "chevron.right")

            case .appWithWarning:
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.Rainbow.red800)

                    Image(systemName: "chevron.right")
                }

            case .add:
                Image(systemName: "plus")

            case .none:
                EmptyView()
            }
        }
        .font(.body2)
        .foregroundStyle(Color.Material.Shape.separator)
    }
}

extension SharedListAttributedRow where LeadingItem == SharedSettingsItemSystemIcon, TrailingItem == SharedSettingsAccessoryItem {
    init(
        iconName: String,
        title: String,
        role: SharedListAtributedRowRole = .normal,
        actionIconType: SharedSettingsAccessoryItem.ActionIconType = .none,
        action: (() -> Void)? = nil
    ) {
        self.init(
            leadingItem: { SharedSettingsItemSystemIcon(iconName: iconName) },
            title: title,
            role: role,
            trailingItem: { SharedSettingsAccessoryItem(type: actionIconType) },
            action: action
        )
    }
}

// MARK: - Role

enum SharedListAtributedRowRole {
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

private struct SharedSettingsRowRoleKey: EnvironmentKey {
    static let defaultValue: SharedListAtributedRowRole = .normal
}

extension EnvironmentValues {
    var settingsRowRole: SharedListAtributedRowRole {
        get { self[SharedSettingsRowRoleKey.self] }
        set { self[SharedSettingsRowRoleKey.self] = newValue }
    }
}
