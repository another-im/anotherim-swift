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
        VStack(spacing: SharedStyle.Spacing.small) {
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

// MARK: - Rows

/// The Encryption tile (contact-info.ts): the closed padlock while the
/// chat is encrypted, the open one in the warning colour while not; it
/// opens their OMEMO keys.
struct ContactEncryptionTile: View {
    @ObservedObject var model: OMEMODevicesModel
    let action: () -> Void

    var body: some View {
        let off = (model.chatState?.enabled ?? model.isEnabled) == false
        Button(action: action) {
            ContactActionTileLabel(
                systemImage: off ? "lock.open.fill" : "lock.fill",
                title: String(localized: "ContactInfo.tile.encryption", defaultValue: "Encryption"),
                tint: off ? SharedStyle.Colors.Status.orange : SharedStyle.Colors.Elements.active
            )
        }
        .buttonStyle(ContactActionTileStyle())
        .accessibilityIdentifier("contact.tile.encryption")
    }
}

/// "Only devices with modern encryption" (views/modern-only.ts): the
/// chat's OMEMO mode as one switch, on `modern`, off `auto` (a `legacy`
/// set elsewhere reads as off, and nothing here writes it). Greyed while
/// offline or while the mode is being read; a refusal is said and the
/// switch goes back.
struct ContactModernOnlyRow: View {
    @ObservedObject var model: OMEMODevicesModel
    let isOnline: Bool
    let onError: (String) -> Void

    var body: some View {
        InfoToggleRow(
            title: String(localized: "ContactInfo.modernOnly.title", defaultValue: "Only devices with modern encryption"),
            subtitle: String(localized: "ContactInfo.modernOnly.subtitle", defaultValue: "Older apps of theirs won't be able to read your messages."),
            isOn: Binding(
                get: { model.mode == .modern },
                set: { on in
                    Task {
                        do {
                            try await model.setModernOnly(on)
                        } catch {
                            let reason = XMPPError.from(error).message
                            onError(String(localized: "ContactInfo.modernOnly.failed", defaultValue: "Could not change the encryption: \(reason)"))
                        }
                    }
                }
            )
        )
        .disabled(!isOnline || model.mode == nil)
        .accessibilityIdentifier("contact.modernOnly")
    }
}

/// "Devices": a line per device they are online on (views/device-rows.ts),
/// its glyph, its name with the resource's own part dimmed after it, and
/// when it was last used; no dots or states, the line under their name
/// says those.
struct ContactDevicesRow: View {
    let devices: [ContactDevice]

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
            Text(String(localized: "ContactInfo.field.devices", defaultValue: "Devices"))
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            ForEach(devices) { device in
                HStack(spacing: SharedStyle.Spacing.halfBig) {
                    Image(systemName: device.systemImage)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    (Text(device.name.isEmpty ? String(localized: "Omemo.devices.unnamed", defaultValue: "Unnamed device") : device.name)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        + Text(verbatim: device.tag.map { " \($0)" } ?? "")
                        .foregroundStyle(SharedStyle.Colors.Text.sub))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                    Spacer(minLength: SharedStyle.Spacing.small)
                    if let seen = device.seenText() {
                        Text(seen)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .lineLimit(1)
                    }
                }
                .font(SharedStyle.Fonts.subheadline)
            }
        }
        .listRowInsets(EdgeInsets(
            top: SharedStyle.Spacing.medium,
            leading: SharedStyle.Padding.default,
            bottom: SharedStyle.Spacing.medium,
            trailing: SharedStyle.Padding.default
        ))
        .accessibilityElement(children: .combine)
    }
}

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
        HStack(spacing: SharedStyle.Spacing.default) {
            VStack(alignment: .leading, spacing: 2) {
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
                    .font(SharedStyle.Fonts.callout)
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
