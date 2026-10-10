import SwiftUI

/// The chat list's header on the phone: "Chats", the sync state under it,
/// and the pencil's menu in a disc.
struct MobileChatsListHeader<ComposeItems: View>: ViewModifier {
    let subtitle: String?
    @ViewBuilder let composeItems: () -> ComposeItems

    func body(content: Content) -> some View {
        content.sharedTopBar(
            title: String(localized: .chatsListTitle),
            subtitle: subtitle,
            trailing: {
                Menu {
                    composeItems()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(SharedStyle.Fonts.icon)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .frame(width: SharedStyle.TopBar.actionsHeight, height: SharedStyle.TopBar.actionsHeight)
                        .background {
                            Circle()
                                .fill(SharedStyle.Colors.Background.light)
                                .shadow(color: .black.opacity(0.08), radius: 10, x: 0, y: 4)
                        }
                }
                .menuIndicator(.hidden)
                .accessibilityLabel(String(localized: .chatsListNewChat))
            }
        )
    }
}
