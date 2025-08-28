import SwiftUI

enum SharedListRowIconType {
    case charCircle(String)
    case image(Image, Color)
    case none
}

enum SharedListRowIconSize {
    case list
    case chat

    var size: CGFloat {
        switch self {
        case .list:
            return 44.0

        case .chat:
            return 32.0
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
                    .font(.body1)
            }

        case .image(let image, let color):
            ZStack {
                Circle()
                    .frame(width: iconSize.size, height: iconSize.size)
                    .foregroundStyle(Color.clearTappable)
                    .overlay {
                        image
                            .foregroundStyle(color)
                    }
            }

        case .none:
            Rectangle()
                .fill(Color.clear)
                .frame(width: 0.1, height: iconSize.size)
        }
    }
}
