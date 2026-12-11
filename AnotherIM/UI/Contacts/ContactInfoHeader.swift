import SwiftUI

// MARK: - Header

/// The top of the contact page (anotherim-js contact-info.ts `#head`): the
/// picture, the name with its presence dot and a pencil where it can be
/// renamed, and the chat header's line under it -- their mood or status,
/// else their last seen, else the state.
struct ContactInfoHeader<Avatar: View>: View {
    @ObservedObject var presence: ChatPeerPresence
    let name: String
    let lastSeen: Date?
    let isBlocked: Bool
    let isEditable: Bool
    let onRename: () -> Void
    @ViewBuilder let avatar: () -> Avatar

    var body: some View {
        let line = ContactInfoViewModel.headerLine(presence.line, lastSeen: lastSeen)
        VStack(spacing: SharedStyle.Space.x4) {
            avatar()
                .padding(.bottom, SharedStyle.Space.x4)

            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x6) {
                Text(name)
                    .font(SharedStyle.Fonts.title3.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)

                if let dot = Self.toneColor(line.tone), !isBlocked {
                    Circle()
                        .fill(dot)
                        .frame(width: 9, height: 9)
                        .accessibilityHidden(true)
                }

                if isEditable {
                    Button(action: onRename) {
                        Image(systemName: "pencil")
                            .font(SharedStyle.Fonts.callout.weight(.semibold))
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Edit name"))
                }
            }

            if isBlocked {
                Label(String(localized: "Contacts.Status.blocked", defaultValue: "Blocked"), systemImage: "hand.raised.fill")
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
            } else if !line.text.isEmpty {
                Text(line.text)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The dot's colour for `PersonLine.tone` (the contact list's colours);
    /// none while offline.
    static func toneColor(_ tone: String) -> Color? {
        switch tone {
        case "available", "recent", "chat", "away", "xa", "dnd": SharedStyle.Colors.Status.presence(tone)
        default: nil
        }
    }
}
