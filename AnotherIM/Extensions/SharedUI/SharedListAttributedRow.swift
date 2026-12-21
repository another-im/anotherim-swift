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

/// a settings row's icon: an outline symbol in its colour on a pale square of the same colour (`SharedSettingsIcon`),
/// small enough that the row keeps the system's height; a destructive row's colour is red
struct SharedSettingsItemSystemIcon: View {
    @Environment(\.settingsRowRole) private var role

    let iconName: String

    var body: some View {
        let icon = SharedSettingsIcon(iconName)
        let color = role == .destructive ? Color(.systemRed) : icon.color
        let side = SharedStyle.Fonts.element(26)
        Image(systemName: icon.symbol)
            .font(SharedStyle.Fonts.shapeGlyph(side * 0.56, weight: .medium))
            .foregroundStyle(color.opacity(0.75))
            .frame(width: side, height: side)
            .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: side * 0.26, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// each settings symbol's outline form and colour, the system settings' colours for the same kinds of thing
struct SharedSettingsIcon {
    let symbol: String
    let color: Color

    init(_ name: String) {
        let entry = Self.table[name]
        symbol = entry?.0 ?? name
        color = entry?.1 ?? Color(.systemGray)
    }

    private static let table: [String: (String, Color)] = [
        // the categories
        "hand.raised": ("hand.raised", Color(.systemBlue)),
        "lock": ("hand.raised", Color(.systemBlue)),
        "lock.shield": ("lock", Color(.systemGreen)),
        "bell": ("bell.badge", Color(.systemRed)),
        "paintpalette": ("paintpalette", Color(.systemIndigo)),
        "externaldrive": ("externaldrive", Color(.systemGray)),
        "ladybug": ("ladybug", Color(.systemGray)),
        "wrench.and.screwdriver": ("wrench.and.screwdriver", Color(.systemGray)),
        "apple.logo": ("gearshape", Color(.systemGray)),
        "star": ("star", Color(.systemYellow)),
        "ellipsis.curlybraces": ("chevron.left.forwardslash.chevron.right", Color(.systemGray)),
        "person.badge.plus": ("person.badge.plus", Color(.systemBlue)),
        // an account
        "power": ("power", Color(.systemGreen)),
        "network": ("network", Color(.systemBlue)),
        "key": ("key", Color(.systemGray)),
        "key.horizontal": ("key.horizontal", Color(.systemGray)),
        "qrcode": ("qrcode", Color(.systemBlue)),
        "checkmark.shield": ("checkmark.shield", Color(.systemGreen)),
        "laptopcomputer.and.iphone": ("laptopcomputer.and.iphone", Color(.systemBlue)),
        "clock.arrow.2.circlepath": ("clock.arrow.2.circlepath", Color(.systemTeal)),
        "person.crop.circle.badge.xmark": ("person.crop.circle.badge.xmark", Color(.systemRed)),
        "arrow.left.arrow.right": ("arrow.left.arrow.right", Color(.systemPurple)),
        "trash": ("trash", Color(.systemRed)),
        "person.badge.minus": ("person.badge.minus", Color(.systemRed)),
        "person.fill.xmark": ("person.crop.circle.badge.xmark", Color(.systemRed)),
        // privacy
        "checkmark.bubble": ("checkmark.bubble", Color(.systemBlue)),
        "person.3": ("person.3", Color(.systemBlue)),
        "ellipsis.bubble": ("ellipsis.bubble", Color(.systemBlue)),
        "clock": ("clock", Color(.systemBlue)),
        "questionmark.bubble": ("questionmark.bubble", Color(.systemOrange)),
        "questionmark.video": ("questionmark.video", Color(.systemOrange)),
        "person.badge.clock": ("person.badge.clock", Color(.systemOrange)),
        "link": ("link", Color(.systemTeal)),
        "doc.badge.ellipsis": ("doc", Color(.systemTeal)),
        "network.badge.shield.half.filled": ("network.badge.shield.half.filled", Color(.systemTeal)),
        "clock.arrow.circlepath": ("clock.arrow.circlepath", Color(.systemGray)),
        "server.rack": ("server.rack", Color(.systemGray)),
        // security
        "timer": ("timer", Color(.systemGreen)),
        "lock.fill": ("lock", Color(.systemGreen)),
        // appearance
        "swirl.circle.righthalf.filled": ("circle.lefthalf.filled", Color(.systemIndigo)),
        "textformat.size": ("textformat.size", Color(.systemIndigo)),
        "character.cursor.ibeam": ("character.cursor.ibeam", Color(.systemIndigo)),
        "textformat": ("bold.italic.underline", Color(.systemIndigo)),
        "menubar.rectangle": ("menubar.rectangle", Color(.systemIndigo)),
        "paintbrush": ("paintbrush", Color(.systemIndigo)),
        // data and storage
        "square.and.arrow.down.on.square": ("square.and.arrow.down", Color(.systemGreen)),
        "folder": ("folder", Color(.systemBlue)),
        "wifi": ("wifi", Color(.systemBlue)),
        "antenna.radiowaves.left.and.right": ("antenna.radiowaves.left.and.right", Color(.systemGreen)),
        // debug and networks
        "square.and.arrow.up": ("square.and.arrow.up", Color(.systemGray)),
        "terminal": ("apple.terminal", Color(.systemGray)),
        "personalhotspot": ("personalhotspot", Color(.systemGreen)),
        "personalhotspot.slash": ("personalhotspot.slash", Color(.systemGray))
    ]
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
