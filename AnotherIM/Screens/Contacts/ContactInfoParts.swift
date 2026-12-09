import SwiftfulRouting
import SwiftUI
import UIKit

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

// MARK: - Action tiles

/// One of the buttons under the header (the web's tiles; the Contacts
/// app's message/call/video buttons): a symbol over a caption, on a rounded tile.
struct ContactActionTileLabel: View {
    let systemImage: String
    let title: String
    var tint: Color = SharedStyle.Colors.Elements.active

    var body: some View {
        VStack(spacing: SharedStyle.Space.x4) {
            Image(systemName: systemImage)
                .font(SharedStyle.Fonts.glyph)
                .symbolVariant(.fill)
                .symbolRenderingMode(.hierarchical)
                .frame(height: SharedStyle.Fonts.element(24))
            Text(title)
                .font(SharedStyle.Fonts.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity)
        .padding(.vertical, SharedStyle.Space.x8)
        .padding(.horizontal, SharedStyle.Space.x4)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
        .contentShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
    }
}

/// A tile that dims while pressed and when disabled.
struct ContactActionTileStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.5 : 1) : 0.4)
    }
}

// MARK: - Rows

/// A fact: the value over its caption (the web's `#fact`), copied from
/// its menu; mail, phone and site values open. An address keeps to one
/// line, cut in the middle where it must (the web's `.jidline`), never
/// broken inside a word; the copy beside it has all of it.
struct ContactFieldRow<Trailing: View>: View {
    let caption: String
    let value: String
    var link: URL?
    var isAddress = false
    let onCopy: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(caption)
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                valueText
                    .font(SharedStyle.Fonts.callout)
                    .multilineTextAlignment(.leading)
                    .lineLimit(isAddress ? 1 : nil)
                    .truncationMode(.middle)
                    .help(isAddress ? value : "")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .listRowInsets(SharedStyle.Row.insets)
        .contextMenu {
            Button(String(localized: .chatMessageActionsCopy), systemImage: "document.on.document", action: onCopy)
        }
    }

    @ViewBuilder private var valueText: some View {
        if let link {
            Link(destination: link) {
                Text(value)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
        } else {
            Text(value)
                .foregroundStyle(SharedStyle.Colors.Text.main)
        }
    }
}

extension ContactFieldRow where Trailing == EmptyView {
    init(caption: String, value: String, link: URL? = nil, onCopy: @escaping () -> Void) {
        self.init(caption: caption, value: value, link: link, onCopy: onCopy, trailing: { EmptyView() })
    }
}
