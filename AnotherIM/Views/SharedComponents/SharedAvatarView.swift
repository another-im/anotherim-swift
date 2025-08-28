import SwiftUI

enum SharedListRowIconType {
    case charCircle(String)
    case image(Image, Color)
    case none
}

struct SharedAvatarView: View {
    let iconType: SharedListRowIconType

    var body: some View {
        switch iconType {
        case .charCircle(let str):
            let char = str.firstLetter
            let color = str.firstLetterColor
            ZStack {
                Circle()
                    .frame(width: 44, height: 44)
                    .foregroundStyle(color)
                Text(char)
                    .foregroundStyle(.white)
                    .font(.body1)
            }

        case .image(let image, let color):
            ZStack {
                Circle()
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Color.clearTappable)
                    .overlay {
                        image
                            .foregroundStyle(color)
                    }
            }

        case .none:
            Rectangle()
                .fill(Color.clear)
                .frame(width: 0.1, height: 44)
        }
    }
}
