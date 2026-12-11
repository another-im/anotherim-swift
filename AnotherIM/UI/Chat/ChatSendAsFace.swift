import SwiftUI

/// The sending account's picture at the start of the field's first line, while another connected account holds
/// the same chat (style guide 4в32); a tap lists the accounts, each with its picture and address, the one in use
/// ticked, and a pick opens the chat on that account in this one's place.
struct ChatSendAsFace: View {
    @ObservedObject var sendAs: ChatSendAs
    let avatars: AvatarService
    let onPick: (BareJID) -> Void

    @State private var showsAccounts = false
    @ScaledMetric(relativeTo: .body) private var listWidth: CGFloat = 260

    var body: some View {
        Button {
            showsAccounts = true
        } label: {
            KitAvatar(avatars: avatars, jid: sendAs.owner, account: sendAs.owner, size: .extraSmall)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Chat.sendAs.label", defaultValue: "Sending as \(sendAs.owner.rawValue)"))
        .accessibilityIdentifier("chat.sendAs")
        .popover(isPresented: $showsAccounts, arrowEdge: .bottom) {
            VStack(spacing: 0) {
                ForEach([sendAs.owner] + sendAs.others, id: \.self) { account in
                    Button {
                        showsAccounts = false
                        if account != sendAs.owner { onPick(account) }
                    } label: {
                        row(account)
                    }
                    .buttonStyle(KitRowButtonStyle())
                    .accessibilityAddTraits(account == sendAs.owner ? .isSelected : [])
                }
            }
            .padding(.vertical, SharedStyle.Space.x4)
            .frame(width: listWidth)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func row(_ account: BareJID) -> some View {
        HStack(spacing: SharedStyle.Space.x8) {
            KitAvatar(avatars: avatars, jid: account, account: account, size: .extraSmall)
            address(account)
            Spacer(minLength: 0)
            Image(systemName: "checkmark")
                .font(SharedStyle.Fonts.body.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .opacity(account == sendAs.owner ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, SharedStyle.Space.x12)
        .padding(.vertical, SharedStyle.Space.x6)
        .frame(minHeight: SharedStyle.Fonts.element(36))
        .contentShape(Rectangle())
    }

    /// whole where it fits; else cut at the row's edge and faded out towards it
    private func address(_ account: BareJID) -> some View {
        let words = Text(account.rawValue)
            .font(SharedStyle.Fonts.body)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .lineLimit(1)
        return ViewThatFits(in: .horizontal) {
            words
            words
                .fixedSize()
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
        }
    }
}
