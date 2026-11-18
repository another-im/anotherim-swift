import SwiftfulRouting
import SwiftUI
import UIKit

// MARK: - The views line
/// Who read our message in a room, Telegram's way (anotherim-js
/// views/room-views.ts; the user, 2026-11-18: "Let it work like
/// Telegram"): one check sent, the pair once any occupant's read point
/// reached it, and the message's menu headed by the pair, "N views" and a
/// few readers' faces; a tap on that line lists them (`ChatRoomReadersPage`).
/// With no reader the line is absent, rather than saying "0 views". A 1:1
/// chat keeps its eye (`ChatReadEye`), and a room has none.
struct ChatViewsMenuHead: View {
    let readBy: ChatReadBy
    /// The pair and the faces, drawn into one picture (`ChatReaderFaces`):
    /// a menu's item shows a picture, not a view.
    let picture: UIImage
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(readBy.views)
            } icon: {
                Image(uiImage: picture)
                    .renderingMode(.original)
            }
        }
        .accessibilityLabel(readBy.title)
    }
}

/// One face of a reader: their picture where the room shows their real JID
/// and it is at hand, else their letters, keyed as the chat keys an
/// author's (`RoomAuthorsModel.letterKey`).
struct ChatReaderFace {
    /// Whose picture or letters.
    let key: BareJID
    let name: String
    let image: UIImage?

    /// The reader's face in `authors`' room, their picture from `avatars`.
    @MainActor
    static func of(_ reader: ChatRoomReader, authors: RoomAuthorsModel, avatars: AvatarService, owner: BareJID) -> ChatReaderFace? {
        if let jid = realJID(of: reader, authors: authors) {
            return ChatReaderFace(key: jid, name: reader.name, image: avatars.image(for: jid, account: owner))
        }
        guard let key = authors.letterKey(forNick: reader.nick.isEmpty ? reader.name : reader.nick) else { return nil }
        return ChatReaderFace(key: key, name: reader.name, image: nil)
    }

    /// The reader's real JID: theirs from libtacky, else what the room shows for their nick.
    @MainActor
    static func realJID(of reader: ChatRoomReader, authors: RoomAuthorsModel) -> BareJID? {
        let bare = reader.realJid.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        if !bare.isEmpty, let jid = try? BareJID(bare) { return jid }
        return reader.nick.isEmpty ? nil : authors.realJID(forNick: reader.nick)
    }
}

/// The views line's picture: the read pair in the accent and up to three
/// faces overlapping, each drawn once for the faces it shows (a row's menu
/// is built again at every redraw of the row).
@MainActor
enum ChatReaderFaces {
    /// A face's side in points, and how far the next one overlaps it.
    static let side: CGFloat = 22
    static let overlap: CGFloat = 7

    private static let drawn: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 64
        return cache
    }()

    static func image(_ faces: [ChatReaderFace], scale: CGFloat) -> UIImage {
        let key = cacheKey(faces, scale: scale) as NSString
        if let image = drawn.object(forKey: key) { return image }
        let renderer = ImageRenderer(content: Strip(faces: faces))
        renderer.scale = scale
        let image = (renderer.uiImage ?? UIImage()).withRenderingMode(.alwaysOriginal)
        drawn.setObject(image, forKey: key)
        return image
    }

    /// What tells two pictures apart: the faces, whose picture each has, the scale.
    static func cacheKey(_ faces: [ChatReaderFace], scale: CGFloat) -> String {
        let parts = faces.map { face in
            "\(face.key.rawValue)|\(face.name)|\(face.image.map { String(UInt(bitPattern: ObjectIdentifier($0).hashValue)) } ?? "-")"
        }
        return "\(scale)\n" + parts.joined(separator: "\n")
    }

    /// The pair, then the faces, each ringed by the menu's background.
    private struct Strip: View {
        let faces: [ChatReaderFace]

        var body: some View {
            HStack(spacing: 6) {
                HStack(spacing: -4) {
                    Image(systemName: "checkmark")
                    Image(systemName: "checkmark")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                HStack(spacing: -ChatReaderFaces.overlap) {
                    ForEach(Array(faces.enumerated()), id: \.offset) { _, face in
                        picture(face)
                            .frame(width: ChatReaderFaces.side, height: ChatReaderFaces.side)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
                    }
                }
            }
            .padding(1)
        }

        @ViewBuilder
        private func picture(_ face: ChatReaderFace) -> some View {
            if let image = face.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                SharedLetterAvatarView(jid: face.key, size: ChatReaderFaces.side, letterSource: face.name)
            }
        }
    }
}

// MARK: - The readers' page
/// "Read by N people" (room-views.ts `openReaders`): one row a reader, their
/// picture, their name and the real JID where the room shows it, a tap
/// their card. No "when": the read point says only that they got this far.
/// Shown in the modal (`SharedModal`), so a card opens over it with Back.
struct ChatRoomReadersPage: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel
    @ObservedObject private var authors: RoomAuthorsModel
    let readBy: ChatReadBy
    /// "@nick" into the chat's field, from a card opened here.
    var onMention: ((String) -> Void)?

    init(room: RoomViewModel, readBy: ChatReadBy, onMention: ((String) -> Void)? = nil) {
        self.room = room
        _authors = ObservedObject(wrappedValue: room.authors)
        self.readBy = readBy
        self.onMention = onMention
    }

    var body: some View {
        List {
            ForEach(readBy.readers, id: \.reader) { reader in
                Button {
                    open(reader)
                } label: {
                    row(reader)
                }
                .buttonStyle(.plain)
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedPageBar(title: readBy.title)
    }

    private func row(_ reader: ChatRoomReader) -> some View {
        HStack(spacing: SharedStyle.Spacing.big) {
            face(reader)
            VStack(alignment: .leading, spacing: 2) {
                Text(reader.name)
                    .font(SharedStyle.Fonts.body2semibold)
                    .foregroundStyle(authors.color(forNick: reader.nick) ?? SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                if let subtitle = Self.subtitle(of: reader) {
                    Text(subtitle)
                        .font(SharedStyle.Fonts.sub1)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private func face(_ reader: ChatRoomReader) -> some View {
        if let jid = ChatReaderFace.realJID(of: reader, authors: authors) {
            PeerAvatarView(avatars: env.avatars, jid: jid, account: room.owner, iconSize: .small, letterSource: reader.name)
        } else if let key = authors.letterKey(forNick: reader.nick.isEmpty ? reader.name : reader.nick) {
            SharedAvatarView(iconType: .charCircle(key), iconSize: .small, letterSource: reader.name)
        }
    }

    /// The real JID under the name, where the room shows it and it is not the name itself.
    static func subtitle(of reader: ChatRoomReader) -> String? {
        reader.realJid.isEmpty || reader.realJid == reader.name ? nil : reader.realJid
    }

    /// Their card, pushed in the modal (room-views.ts `readerItems`): by
    /// the nick while they are in, else by the real JID, else by the nick
    /// the card says is gone.
    private func open(_ reader: ChatRoomReader) {
        let card = Self.card(for: reader, present: room.memberRows.contains { $0.occupant?.nick == reader.nick && !reader.nick.isEmpty })
        router.showModal(in: modal) { [room, onMention] in
            RoomMemberCard(room: room, nick: card.nick, memberJID: card.memberJID, onMention: onMention)
        }
    }

    /// Which card a reader's row opens: `present` says their nick is in the room now.
    static func card(for reader: ChatRoomReader, present: Bool) -> (nick: String, memberJID: String?) {
        let jid = reader.realJid.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        if !reader.nick.isEmpty, present || jid.isEmpty {
            return (reader.nick, nil)
        }
        return ("", jid.isEmpty ? nil : jid)
    }
}
