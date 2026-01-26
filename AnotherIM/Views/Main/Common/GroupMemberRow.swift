import another_xmpp_swift
import SwiftUI

struct GroupMemberRow: View {
    @Environment(\.router) var router

    let contact: RosterItem?
    let type: ListType

    enum ListType {
        case invite
        case member
    }

    private var name: String {
        guard let contact else { return "example@another.im" }
        return contact.name ?? contact.jid
    }

    var body: some View {
        HStack(spacing: UIConstants.defaultSpacing) {
            SharedAvatarView(
                iconType: .charCircle(name),
                iconSize: .small
            )

            Text(name)
                .font(.body2)
                .foregroundStyle(Color.Material.Text.main)

            Spacer()

            if type == .member {
                Menu {
                    Button {
                        // TODO: - GROUPS: open private chat
                        router.showScreen(.push) { _ in
                            ConversationScreen()
                        }
                    } label: {
                        Label(
                            L10n.Group.Settings.Members.Action.privateChat,
                            systemImage: "bubble"
                        )
                    }

                    Button {
                        router.showScreen(.push) { _ in
                            EncryptionKeysScreen(jid: "")
                        }
                    } label: {
                        Label(
                            L10n.Group.Settings.Members.Action.keys,
                            systemImage: "key.horizontal"
                        )
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Color.Material.Elements.active)
                        .font(.head2semibold)
                        .frame(width: 20, height: 20)
                }
            }
        }
    }
}
