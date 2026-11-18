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

    @ViewBuilder
    var body: some View {
        if let action {
            Button(action: action) {
                content
            }
            .buttonStyle(.plain)
            .environment(\.settingsRowRole, role)
        } else {
            content
                .environment(\.settingsRowRole, role)
        }
    }

    private var content: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            leadingItem

            Text(title)
                .foregroundStyle(role.textColor)

            Spacer()

            trailingItem
        }
        .contentShape(Rectangle())
    }
}

struct SharedSettingsItemSystemIcon: View {
    @Environment(\.settingsRowRole) private var role

    let iconName: String

    var body: some View {
        Image(systemName: iconName)
            .font(SharedStyle.Fonts.title3.weight(.semibold))
            .foregroundStyle(role.iconColor)
            .symbolRenderingMode(.hierarchical)
            .frame(width: SharedStyle.Fonts.element(24), height: SharedStyle.Fonts.element(24), alignment: .center)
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
                HStack(spacing: SharedStyle.Space.x4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(SharedStyle.Colors.Status.red)

                    Image(systemName: "chevron.right")
                }

            case .add:
                Image(systemName: "plus")

            case .none:
                EmptyView()
            }
        }
        .font(SharedStyle.Fonts.callout)
        .foregroundStyle(SharedStyle.Colors.Shape.separator)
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
            SharedStyle.Colors.Text.main

        case .destructive:
            SharedStyle.Colors.Status.red
        }
    }

    var iconColor: Color {
        switch self {
        case .normal:
            SharedStyle.Colors.Shape.black

        case .destructive:
            SharedStyle.Colors.Status.red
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
