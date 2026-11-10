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
        VStack(spacing: SharedStyle.Spacing.small) {
            avatar()
                .padding(.bottom, SharedStyle.Spacing.small)

            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Spacing.medium) {
                Text(name)
                    .font(SharedStyle.Fonts.head2semibold)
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
                            .font(SharedStyle.Fonts.body2semibold)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Edit name"))
                }
            }

            if isBlocked {
                Label(String(localized: "Contacts.Status.blocked", defaultValue: "Blocked"), systemImage: "hand.raised.fill")
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
            } else if !line.text.isEmpty {
                Text(line.text)
                    .font(SharedStyle.Fonts.body3)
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
        case "available", "recent": return SharedStyle.Colors.Status.greenLight
        case "chat": return SharedStyle.Colors.Status.green
        case "away": return SharedStyle.Colors.Status.yellow
        case "xa": return SharedStyle.Colors.Status.orange
        case "dnd": return SharedStyle.Colors.Status.red
        default: return nil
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
        VStack(spacing: SharedStyle.Spacing.small) {
            Image(systemName: systemImage)
                .font(SharedStyle.Fonts.icon)
                .symbolRenderingMode(.hierarchical)
                .frame(height: 24)
            Text(title)
                .font(SharedStyle.Fonts.body4)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity)
        .padding(.vertical, SharedStyle.Padding.small)
        .padding(.horizontal, SharedStyle.Spacing.small)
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

/// The Encryption tile: a closed padlock while messages to them are
/// encrypted, an open one while not (the web's `off` tile).
struct ContactEncryptionTile: View {
    @ObservedObject var model: OMEMODevicesModel
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ContactActionTileLabel(
                systemImage: model.isEnabled == false ? "lock.open" : "lock.fill",
                title: String(localized: .contactInfoEncryptionSection)
            )
        }
        .buttonStyle(ContactActionTileStyle())
    }
}

// MARK: - Rows

/// The one line about OMEMO on the page ("Encrypted · 3 devices, 1 not
/// verified"); the keys themselves are on the security sheet it opens.
struct ContactEncryptionRow: View {
    @ObservedObject var model: OMEMODevicesModel
    let action: () -> Void

    var body: some View {
        let warns = ContactEncryptionSummary.needsAttention(enabled: model.isEnabled, devices: model.devices)
        Button(action: action) {
            HStack(spacing: SharedStyle.Spacing.default) {
                SharedSettingsItemSystemIcon(iconName: model.isEnabled == false ? "lock.open" : "lock.shield")
                Text(ContactEncryptionSummary.text(enabled: model.isEnabled, devices: model.devices) ?? String(localized: .contactInfoEncryptionSection))
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(warns ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.main)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SharedSettingsAccessoryItem(type: .app)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .environment(\.settingsRowRole, warns ? .destructive : .normal)
    }
}

/// A fact: the value over its caption (the web's `#fact`), copied from
/// its menu; mail, phone and site values open.
struct ContactFieldRow<Trailing: View>: View {
    let caption: String
    let value: String
    var link: URL?
    let onCopy: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            VStack(alignment: .leading, spacing: 2) {
                Text(caption)
                    .font(SharedStyle.Fonts.body4)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                valueText
                    .font(SharedStyle.Fonts.body2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .listRowInsets(EdgeInsets(
            top: SharedStyle.Spacing.medium,
            leading: SharedStyle.Padding.default,
            bottom: SharedStyle.Spacing.medium,
            trailing: SharedStyle.Padding.default
        ))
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

// MARK: - The address as a QR code

/// Their address as `xmpp:` in a QR code, to be scanned from another phone
/// (the web's QR button beside the address).
struct ContactAddressQRSheet: View {
    @Environment(\.dismiss) private var dismiss

    let name: String
    let jid: String
    /// What the code says; `xmpp:` and the address when not given (a group's has `?join`).
    var uri: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: SharedStyle.Spacing.big) {
                if let image = QRCodeImage.make(uri ?? "xmpp:\(jid)") {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .padding(SharedStyle.Padding.default)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
                        .frame(maxWidth: 260)
                        .accessibilityLabel(jid)
                }
                Text(jid)
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.center)
            }
            .padding(SharedStyle.Padding.default)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Invite.close", defaultValue: "Close")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
