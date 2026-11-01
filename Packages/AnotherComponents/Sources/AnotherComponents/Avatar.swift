import AnotherDesign
import AnotherFormat
import SwiftUI

/// Who an avatar is of. Its size is the component's to choose.
public struct Avatar: Sendable {
    public enum Shape: Sendable { case person, room }

    public var name: String
    /// Picks the tone, so a person keeps their colour wherever they appear.
    public var jid: String
    public var image: Image?
    public var shape: Shape
    public var presence: Presence?

    public init(name: String, jid: String, image: Image? = nil, shape: Shape = .person, presence: Presence? = nil) {
        (self.name, self.jid, self.image, self.shape, self.presence) = (name, jid, image, shape, presence)
    }

    public var tone: AvatarTone {
        AvatarTone.allCases[avatarIndex(of: jid, count: AvatarTone.allCases.count)]
    }
}

/// A picture, or initials on the person's tone; a circle for a person, a
/// rounded square for a room; presence at the corner.
public struct AvatarView: View {
    let avatar: Avatar
    let size: CGFloat

    public init(_ avatar: Avatar, size: CGFloat) {
        (self.avatar, self.size) = (avatar, size)
    }

    public var body: some View {
        let clip = avatar.shape == .room ? AnyShape(.rect(cornerRadius: size / 4)) : AnyShape(.circle)
        Group {
            if let image = avatar.image {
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
        case .online: Text("Online")
        case .away: Text("Away")
        case .busy: Text("Busy")
        case .offline: Text("Offline")
        }
    }
}
