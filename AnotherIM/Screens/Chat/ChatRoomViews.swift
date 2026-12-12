import SwiftfulRouting
import SwiftUI
import UIKit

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

/// The views line's picture: up to three faces in a stack, the newest
/// reader's on top, drawn once for the faces and the appearance it shows (a
/// row's menu is built again at every redraw of the row). No wider than a
/// menu's icon column holds: a wider picture the menu shrinks to fit, the
/// faces with it, and stands it out of line with the icons under it.
@MainActor
enum ChatReaderFaces {
    /// A face's side in points at the standard text size: the menu's row asks
    /// for it at the size its own icons are (`ScaledMetric`, the body's).
    static let side: CGFloat = 24
    /// The widest picture a menu draws at its own size, to a face's side
    /// (measured, iOS 26 and 27: 34 pt at the standard text size).
    static let slotToSide: CGFloat = 34 / 24
    /// The clear ring between a face and the one it overlaps.
    static let gap: CGFloat = 1.5

    private static let drawn: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 64
        return cache
    }()

    static func image(_ faces: [ChatReaderFace], side: CGFloat, scale: CGFloat, colorScheme: ColorScheme) -> UIImage {
        let key = cacheKey(faces, side: side, scale: scale, colorScheme: colorScheme) as NSString
        if let image = drawn.object(forKey: key) {
            return image
        }
        // a renderer knows no appearance of its own: it draws light unless told
        let renderer = ImageRenderer(content: Strip(faces: faces, side: side).environment(\.colorScheme, colorScheme))
        renderer.scale = scale
        let image = (renderer.uiImage ?? UIImage()).withRenderingMode(.alwaysOriginal)
        drawn.setObject(image, forKey: key)
        return image
    }

    /// What tells two pictures apart: the faces, whose picture each has, their side, the scale, the appearance.
    static func cacheKey(_ faces: [ChatReaderFace], side: CGFloat, scale: CGFloat, colorScheme: ColorScheme) -> String {
        let parts = faces.map { face in
            "\(face.key.rawValue)|\(face.name)|\(face.image.map { String(UInt(bitPattern: ObjectIdentifier($0).hashValue)) } ?? "-")"
        }
        return "\(side)|\(scale)|\(colorScheme == .dark ? "dark" : "light")\n" + parts.joined(separator: "\n")
    }

    /// The faces, each cut clear of the one under it: the gap shows the menu
    /// itself, whatever its ground is. On a light menu a face wears a thin
    /// contour, a pale picture being lost on it (the user, 2026-11-18).
    private struct Strip: View {
        let faces: [ChatReaderFace]
        let side: CGFloat
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            HStack(spacing: step - side) {
                // the newest reader is first, and the last drawn lies on top
                ForEach(Array(faces.reversed().enumerated()), id: \.offset) { _, face in
                    picture(face)
                        .frame(width: side, height: side)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(.primary.opacity(colorScheme == .light ? 0.18 : 0), lineWidth: 1))
                        .overlay(Circle().inset(by: -ChatReaderFaces.gap / 2).stroke(lineWidth: ChatReaderFaces.gap).blendMode(.destinationOut))
                }
            }
            .compositingGroup()
        }

        /// How far a face stands from the one before it: the stack fills the slot and no more.
        private var step: CGFloat {
            guard faces.count > 1 else { return 0 }
            return side * (ChatReaderFaces.slotToSide - 1) / CGFloat(faces.count - 1)
        }

        @ViewBuilder
        private func picture(_ face: ChatReaderFace) -> some View {
            if let image = face.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                SharedLetterAvatarView(jid: face.key, size: side, letterSource: face.name)
            }
        }
    }
}

// MARK: - The readers' page
