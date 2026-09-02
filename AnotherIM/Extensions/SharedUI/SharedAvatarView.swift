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
    case large

    var size: CGFloat {
        switch self {
        case .extraSmall:
            return 24.0

        case .small:
            return 36.0

        case .medium:
            return 44.0

        case .large:
            return 100.0
        }
    }
}

struct SharedAvatarView: View {
    let iconType: SharedListRowIconType
    let iconSize: SharedListRowIconSize

    var body: some View {
        switch iconType {
        case .charCircle(let jid):
            charCircle(jid)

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

private extension SharedAvatarView {
    func charCircle(_ jid: BareJID) -> some View {
        let diameter = iconSize.size
        let bareJID = jid.rawValue
        let style = SharedStyle.Avatar.style(for: bareJID)
        let letter = SharedStyle.Avatar.letter(for: bareJID)
        let fontSize = avatarFontSize(for: letter, diameter: diameter)
        let font = UIFont.systemFont(ofSize: fontSize, weight: .medium)
        let verticalOffset = (font.capHeight - font.ascender - font.descender) / 2

        return ZStack {
            Circle()
                .fill(style.fill)

            Text(letter)
                .font(.system(size: fontSize, weight: .medium))
                .foregroundStyle(style.ink)
                .offset(y: verticalOffset)
        }
        .frame(width: diameter, height: diameter)
    }

    func avatarFontSize(for letter: String, diameter: CGFloat) -> CGFloat {
        let maximumSize = diameter * 0.5
        let targetWidth = diameter * 0.42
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
