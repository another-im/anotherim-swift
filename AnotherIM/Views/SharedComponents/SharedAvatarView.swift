import SwiftUI

enum SharedListRowIconType {
    case charCircle(String)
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
            return 32.0

        case .medium:
            return 44.0

        case .large:
            return 100.0
        }
    }

    var font: Font {
        switch self {
        case .extraSmall:
            .body3

        case .small, .medium:
            .body1

        case .large:
            .head1semibold
        }
    }
}

struct SharedAvatarView: View {
    let iconType: SharedListRowIconType
    let iconSize: SharedListRowIconSize

    var body: some View {
        switch iconType {
        case .charCircle(let str):
            let char = str.firstLetter
            let color = str.firstLetterColor
            ZStack {
                Circle()
                    .frame(width: iconSize.size, height: iconSize.size)
                    .foregroundStyle(color)
                Text(char)
                    .foregroundStyle(.white)
                    .font(iconSize.font)
            }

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
