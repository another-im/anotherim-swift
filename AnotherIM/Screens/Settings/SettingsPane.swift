import SwiftfulRouting
import SwiftUI

enum SettingsPage: Hashable {
    case account(BareJID)
    case privacy
    case security
    case notifications
    case interface
    case attachments
    case debug
}

/// the settings' categories by name, as anotherim-js names them: the row and its page say the same
enum SettingsTitle {
    static var privacy: String { String(localized: "Settings.category.privacy", defaultValue: "Privacy") }
    static var security: String { String(localized: "Settings.category.security", defaultValue: "Security") }
    static var notifications: String { String(localized: "Settings.category.notifications", defaultValue: "Notifications") }
    static var appearance: String { String(localized: "Settings.category.appearance", defaultValue: "Appearance") }
    static var storage: String { String(localized: "Settings.category.storage", defaultValue: "Data and storage") }
}

@MainActor
@Observable
final class SettingsPane {
    private(set) var page: SettingsPage?
    private(set) var content: () -> AnyView = { AnyView(EmptyView()) }

    func show(_ page: SettingsPage, @ViewBuilder _ content: @escaping () -> some View) {
        self.content = { AnyView(content()) }
        self.page = page
    }

    func close() {
        page = nil
    }

    func forget(accountsBut kept: [BareJID]) {
        if case .account(let jid) = page, !kept.contains(jid) {
            close()
        }
    }
}

struct SettingsPaneView: View {
    /// a page's column no wider than the eye takes in at once; the rest of the pane its margins
    static let readableWidth: CGFloat = 640

    let pane: SettingsPane
    @State private var width: CGFloat = 0

    private var margin: CGFloat {
        max(SharedStyle.Space.x16, (width - Self.readableWidth) / 2)
    }

    var body: some View {
        RouterView { _ in
            if pane.page != nil {
                pane.content()
                    .environment(\.isSettingsPaneRoot, true)
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SharedStyle.Colors.Background.light)
            }
        }
        // on the stack, so the pages pushed inside the pane (keys, sessions, history) keep the column too
        .contentMargins(.horizontal, margin, for: .scrollContent)
        .id(pane.page)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

extension View {
    /// A settings row whose section is open in the pane: the whole row
    /// marked, edge to edge, and said to be selected.
    func paneRow(_ isOpen: Bool) -> some View {
        listRowBackground(isOpen ? SharedStyle.Colors.Elements.active.opacity(0.12) : nil)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

extension EnvironmentValues {
    @Entry var settingsPane: SettingsPane?
    @Entry var isSettingsPaneRoot = false
}
