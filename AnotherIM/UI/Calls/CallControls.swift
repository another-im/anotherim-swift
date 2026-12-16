import SwiftUI

/// The calls' measures, one name per place: the round buttons, the picture of whom we call, the camera's small
/// window. A call's screen stands as the system's phone screen does: its buttons keep their size, their words under
/// them grow with the text.
enum CallMetrics {
    /// a control: speaker, mute, camera, flip
    static let control: CGFloat = 58
    /// a control in the one row over video, End among them
    static let compactControl: CGFloat = 48
    /// the answer, decline, hang up and retry
    static let primary: CGFloat = 74
    /// the picture over the name in a voice call; two thirds of it on a short phone
    static let picture: CGFloat = 156
    /// the picture while a video call waits for the peer's camera
    static let videoPicture: CGFloat = 128
    /// below this the screen is a short phone's (4" and 4.7")
    static let shortScreen: CGFloat = 700
    /// our camera's or their camera's small window
    static let pictureInPicture = CGSize(width: 112, height: 164)
    /// the shade behind the strip over video at its darkest: white small words keep 4.5:1 on a white picture, a black
    /// one shows no shade (`CallScreenLayoutTests`)
    static let shade: Double = 0.55
    /// how far past the strip the shade eases out to clear
    static let shadeFade: CGFloat = 48
    /// how long the chrome over video stays after the last touch
    static let chromeHideDelay: Duration = .seconds(5)
    /// how long it stays once the peer's video first comes
    static let chromeFirstSightDelay: Duration = .seconds(2)
}

/// A round button of a call and its word under it: the glyph on a wash, the word in `caption`. Its look is given by
/// the screen (on the peer's or the group's colour, on video, selected).
struct CallRoundButton: View {
    let systemImage: String
    let title: String
    var side: CGFloat = CallMetrics.control
    let fill: Color
    let ink: Color
    /// an edge round the disc, for a white one on a white picture
    var ring: Color = .clear
    var caption: Color = .primary
    var isSelected = false
    /// off at the accessibility text sizes, where a word under a button would break in the middle
    var showsTitle = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: SharedStyle.Space.x6) {
                Image(systemName: systemImage)
                    .font(.system(size: side * 0.38, weight: .semibold))
                    .frame(width: side, height: side)
                    .background(fill, in: Circle())
                    .overlay(Circle().strokeBorder(ring, lineWidth: SharedStyle.Size.hairline))
                    .foregroundStyle(ink)
                if showsTitle {
                    Text(title)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(caption)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: side + SharedStyle.Space.x16)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
