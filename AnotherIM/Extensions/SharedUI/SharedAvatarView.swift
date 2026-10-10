import Foundation
import SwiftUI
import UIKit

enum SharedListRowIconType {
    case charCircle(BareJID)
    case image(Image, Color)
    case none
}

enum SharedListRowIconSize {
    case extraSmall
    case small
    case medium
    /// A chat list row on a desk, Signal's proportion (DesktopChatListRowStyle).
    case desktopRow
    case large
    case profile

    var size: CGFloat {
        switch self {
        case .extraSmall:
            return 24.0

        case .small:
            // The desktop list header's, anotherim-js's 36px.
            return SharedStyle.Platform.pick(36, mac: 36)

        case .medium:
            // A list row's and the chat header's, anotherim-js's 40px.
            return SharedStyle.Platform.pick(44, mac: 40)

        case .desktopRow:
            return SharedStyle.Platform.web(44)

        case .large:
            return 100.0

        case .profile:
            return 112.0
        }
    }
}

struct SharedAvatarView: View {
    let iconType: SharedListRowIconType
    let iconSize: SharedListRowIconSize
    let letterSource: String?

    init(
        iconType: SharedListRowIconType,
        iconSize: SharedListRowIconSize,
        letterSource: String? = nil
    ) {
        self.iconType = iconType
        self.iconSize = iconSize
        self.letterSource = letterSource
    }

    var body: some View {
        switch iconType {
        case .charCircle(let jid):
            SharedLetterAvatarView(
                jid: jid,
                size: iconSize.size,
                letterSource: letterSource
            )

        case .image(let image, let color):
            image
                .resizable()
                .scaledToFill()
                .frame(width: iconSize.size, height: iconSize.size)
                .clipShape(Circle())
                .foregroundStyle(color)

        case .none:
            Rectangle()
                .fill(Color.clear)
                .frame(width: 0.1, height: iconSize.size)
        }
    }
}

struct SharedLetterAvatarView: View {
    let jid: BareJID
    let size: CGFloat
    let letterSource: String?

    init(
        jid: BareJID,
        size: CGFloat,
        letterSource: String? = nil
    ) {
        self.jid = jid
        self.size = size
        self.letterSource = letterSource
    }

    var body: some View {
        let bareJID = jid.rawValue
        let style = SharedStyle.Avatar.style(for: bareJID)
        let normalizedName = letterSource?.trimmingCharacters(in: .whitespacesAndNewlines)
        let letterValue = normalizedName.flatMap { $0.isEmpty ? nil : $0 } ?? bareJID
        let letter = SharedStyle.Avatar.letter(for: letterValue)
        let fontSize = avatarFontSize(for: letter)
        let font = UIFont.systemFont(ofSize: fontSize, weight: .medium)
        let verticalOffset = (font.capHeight - font.ascender - font.descender) / 2

        ZStack {
            Circle()
                .fill(style.fill)

            Text(letter)
                .font(.system(size: fontSize, weight: .medium))
                .foregroundStyle(style.ink)
                .offset(y: verticalOffset)
        }
        .frame(width: size, height: size)
    }

    private func avatarFontSize(for letter: String) -> CGFloat {
        let maximumSize = size * 0.5
        let targetWidth = size * 0.42
        let font = UIFont.systemFont(ofSize: maximumSize, weight: .medium)
        let measuredWidth = (letter as NSString).size(withAttributes: [.font: font]).width

        guard measuredWidth > targetWidth, measuredWidth > 0 else {
            return maximumSize
        }

        return maximumSize * targetWidth / measuredWidth
    }
}

struct SharedToolbarAvatarView: ToolbarContent {
    let iconType: SharedListRowIconType
    let action: () -> Void

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarTrailing) {
                avatarView
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                avatarView
            }
        }
    }

    private var avatarView: some View {
        Button {
            action()
        } label: {
            SharedAvatarView(
                iconType: iconType,
                iconSize: .small
            )
        }
        .buttonStyle(.plain)
    }
}
