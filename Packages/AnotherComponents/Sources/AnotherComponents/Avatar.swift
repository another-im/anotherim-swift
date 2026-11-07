import AnotherDesign
import AnotherFormat
import SwiftUI

/// Who an avatar is of. Its size is the component's to choose.
public struct Avatar: Sendable {
    public enum Shape: Sendable { case person, room }

    public var name: String
    /// Picks the tone, so a person keeps their colour wherever they appear.
    public var jid: String
    /// Whose view of `jid` the picture is: set, the view asks `AvatarPictures` for it.
    public var account: String?
    public var image: Image?
    public var shape: Shape
    public var presence: Presence?

    public init(name: String, jid: String, account: String? = nil, image: Image? = nil, shape: Shape = .person, presence: Presence? = nil) {
        (self.name, self.jid, self.account, self.image, self.shape, self.presence) = (name, jid, account, image, shape, presence)
    }

    public var tone: AvatarTone {
        AvatarTone.allCases[avatarIndex(of: jid, count: AvatarTone.allCases.count)]
    }
}

/// Where every screen's avatars come from: the app hands its pictures in
/// through the environment (`.environment(\.avatarPictures, …)`), so a row,
/// a header and a bubble show the same one. `image` is read while a body
/// is drawn, so an observable store behind it redraws the views it fed.
public struct AvatarPictures: Sendable {
    public var image: @MainActor @Sendable (_ account: String, _ jid: String) -> Image?
    /// Say the picture is wanted; it arrives through `image` later.
    public var request: @MainActor @Sendable (_ account: String, _ jid: String) async -> Void

    public init(
        image: @escaping @MainActor @Sendable (String, String) -> Image?,
        request: @escaping @MainActor @Sendable (String, String) async -> Void
    ) {
        (self.image, self.request) = (image, request)
    }

    /// Initials only: previews and fixtures.
    public static let none = AvatarPictures(image: { _, _ in nil }, request: { _, _ in })
}

public extension EnvironmentValues {
    @Entry var avatarPictures = AvatarPictures.none
}

/// A picture, or initials on the person's tone; a circle for a person, a
/// rounded square for a room; presence at the corner.
public struct AvatarView: View {
    let avatar: Avatar
    let size: CGFloat
    @Environment(\.avatarPictures) private var pictures

    public init(_ avatar: Avatar, size: CGFloat) {
        (self.avatar, self.size) = (avatar, size)
    }

    private var picture: Image? {
        avatar.image ?? avatar.account.flatMap { pictures.image($0, avatar.jid) }
    }

    public var body: some View {
        let clip = avatar.shape == .room ? AnyShape(.rect(cornerRadius: size / 4)) : AnyShape(.circle)
        Group {
            if let image = picture {
                image.resizable().scaledToFill()
            } else {
                Text(verbatim: initials(of: avatar.name))
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(avatar.tone.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(avatar.tone.fill)
            }
        }
        .frame(width: size, height: size)
        .clipShape(clip)
        .overlay(alignment: .bottomTrailing) {
            if let presence = avatar.presence {
                PresenceDot(presence, size: max(8, size * 0.26))
            }
        }
        .accessibilityHidden(true)
        .task(id: avatar.account.map { "\($0) \(avatar.jid)" }) {
            if avatar.image == nil, let account = avatar.account { await pictures.request(account, avatar.jid) }
        }
    }
}

/// Online, away, busy; nothing when offline. Ringed in the background colour
/// so it reads on top of an avatar.
public struct PresenceDot: View {
    let presence: Presence
    let size: CGFloat

    public init(_ presence: Presence, size: CGFloat = 10) {
        (self.presence, self.size) = (presence, size)
    }

    public var body: some View {
        if let color {
            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .overlay(Circle().stroke(.background, lineWidth: size / 5))
                .accessibilityLabel(label)
        }
    }

    private var color: Color? {
        switch presence {
        case .online: .positive
        case .away: .warning
        case .busy: .negative
        case .offline: nil
        }
    }

    private var label: Text {
        switch presence {
        case .online: Text("Online", bundle: .module)
        case .away: Text("Away", bundle: .module)
        case .busy: Text("Busy", bundle: .module)
        case .offline: Text("Offline", bundle: .module)
        }
    }
}
