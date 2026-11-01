import AnotherDesign
import AnotherFormat
import SwiftUI

/// Every component in its states, to check them by eye on each OS and theme
/// (`remote.sh run -ComponentGallery YES`).
public struct ComponentGallery: View {
    public init() {}

    private let alice = Avatar(name: "Alice Smith", jid: "alice@example.org", presence: .online)
    private let bob = Avatar(name: "bob", jid: "bob@example.org", presence: .away)
    private let room = Avatar(name: "Hiking club", jid: "hiking@conference.example.org", shape: .room)
    @State private var picked = true

    public var body: some View {
        NavigationStack {
            List {
                Section("Avatars") {
                    HStack(spacing: Space.medium) {
                        ForEach([AvatarSize.small, AvatarSize.list, AvatarSize.header], id: \.self) { AvatarView(alice, size: $0) }
                        AvatarView(room, size: AvatarSize.header)
                        AvatarView(Avatar(name: "Dmitry Ivanov", jid: "dima@example.org", presence: .busy), size: AvatarSize.list)
                    }
                }
                Section("Rows") {
                    PeerRow(Text(verbatim: "Alice Smith"), subtitle: Text(verbatim: "alice@example.org"), avatar: alice) {
                        Tag(Text(verbatim: "Owner"), style: .tinted(.accent))
                    }
                    Button { picked.toggle() } label: {
                        PeerRow(Text(verbatim: "bob"), subtitle: Text(verbatim: "last seen 5 minutes ago"), avatar: bob) { SelectionMark(picked) }
                    }
                    .buttonStyle(.plain)
                    PeerRow(Text(verbatim: "Hiking club"), subtitle: Text(verbatim: "Invited by Alice"), avatar: room) {
                        DecisionButtons(onAccept: {}, onDecline: {})
                    }
                    PeerRow(Text(verbatim: "Alice Smith"), subtitle: Text(Image(systemName: "phone.arrow.down.left")) + Text(verbatim: " Missed"), avatar: alice) {
                        Text(verbatim: "12:41").font(.listMeta).foregroundStyle(.secondary)
                    }
                }
                Section("Indicators") {
                    HStack(spacing: Space.medium) {
                        UnreadBadge(count: 3)
                        UnreadBadge(count: 120)
                        UnreadBadge(count: 2, mention: true)
                        UnreadBadge(count: 7, muted: true)
                        UnreadBadge(count: 0, markedUnread: true)
                        TypingDots()
                    }
                    HStack(spacing: Space.large) {
                        ForEach([Delivery.sending, .sent, .delivered, .read, .failed], id: \.self) { DeliveryTicks($0) }
                    }
                    HStack(spacing: Space.small) {
                        Tag(Text(verbatim: "You"))
                        Tag(Text(verbatim: "Admin"), style: .tinted(.accent))
                        Tag(Text(verbatim: "This device"), style: .tinted(.positive))
                        Tag(Text(verbatim: "+3"))
                    }
                }
                Section("Transcript") {
                    VStack(spacing: Space.medium) {
                        Pill(Text(verbatim: "Today"))
                        Pill(Text(verbatim: "Alice added Bob to the room"))
                        QuoteView(author: "Alice Smith", tint: alice.tone.ink, snippet: Snippet("Photo", symbol: "photo"), thumbnail: Image(systemName: "mountain.2.fill"))
                        Snippet("See you at the station", prefix: Text(verbatim: "You: ").foregroundStyle(.secondary))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Snippet("half-written reply", prefix: Text(verbatim: "Draft: ").foregroundStyle(.negative))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, Space.small)
                    .listRowBackground(Color.wallpaperBase)
                }
                Section("Banners") {
                    Banner(Text(verbatim: "Messages in this chat are not end-to-end encrypted."), symbol: "lock.open", tint: .warning, onClose: {})
                    Banner(Text(verbatim: "bob@example.org wants to add you as a contact."), title: Text(verbatim: "Contact request"), symbol: "person.badge.plus") {
                        DecisionButtons(onAccept: {}, onDecline: {})
                    }
                }
                .listRowBackground(Color.wallpaperBase)
                Section("Header and actions") {
                    PeerHeader(Text(verbatim: "Alice Smith"), subtitle: Text(verbatim: "online"), avatar: alice, size: .compact)
                    PeerHeader(Text(verbatim: "Alice Smith"), subtitle: Text(verbatim: "alice@example.org"), avatar: alice, size: .large)
                    HStack(spacing: Space.small) {
                        ActionButton("Message", systemImage: "message") {}
                        ActionButton("Audio", systemImage: "phone") {}
                        ActionButton("Video", systemImage: "video") {}
                        ActionButton("Mute", systemImage: "bell.slash") {}
                    }
                    HStack(spacing: Space.large) {
                        ActionButton("Mute", systemImage: "mic.slash.fill", style: .circle, isOn: true) {}
                        ActionButton("Speaker", systemImage: "speaker.wave.2.fill", style: .circle) {}
                        ActionButton("End", systemImage: "phone.down.fill", role: .destructive, style: .circle) {}
                    }
                    .frame(maxWidth: .infinity)
                }
                Section("Media") {
                    HStack(spacing: Space.small) {
                        MediaThumbnail(nil, state: .ready)
                        MediaThumbnail(Image(systemName: "mountain.2.fill"), state: .playable(duration: 75))
                        MediaThumbnail(nil, state: .loading(0.4))
                        MediaThumbnail(nil, state: .remote)
                        MediaThumbnail(nil, state: .failed)
                    }
                    .frame(height: 72)
                    .clipShape(.rect(cornerRadius: 8))
                    FileTile(name: "Hiking route, autumn 2026.pdf", mime: "application/pdf", size: 2_481_000)
                    FileTile(name: "photos.zip", mime: "application/zip", size: 48_000_000, progress: 0.62)
                }
                Section("Keys") {
                    QRCodeView("xmpp:alice@example.org").frame(maxWidth: 180).frame(maxWidth: .infinity)
                    FingerprintView("05e9a3f1c2b4d6e8f0a1b2c3d4e5f60718293a4b5c6d7e8f9a0b1c2d3e4f5061")
                }
            }
            .navigationTitle(Text(verbatim: "Components"))
        }
    }
}

#Preview {
    ComponentGallery()
}
