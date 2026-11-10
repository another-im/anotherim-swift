import SwiftUI

// MARK: - Call log row
/// A call that ended, as its history row records it (`content.type == "call"`,
/// C19 / the JS `call-log-row`): the phrase, the duration when it connected.
struct ChatCallLogView: View {
    let call: TackyCallLog
    let date: Date
    let isOwn: Bool

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.small) {
            Image(systemName: iconName)
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(iconColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(ChatMessagePreview.callPhrase(call))
                    .font(SharedStyle.Fonts.body3semibold)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                HStack(spacing: 4) {
                    Text(ChatDateFormatting.timeOfDayFormatter.string(from: date))
                    if call.durationMilliseconds > 0 {
                        Text("·")
                        Text(durationText)
                    }
                }
                .font(SharedStyle.Fonts.sub1)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .padding(.horizontal, SharedStyle.Padding.medium)
        .padding(.vertical, SharedStyle.Padding.small)
        .materialBackground(cornerRadius: SharedStyle.CornerRadius.default)
    }

    private var iconName: String {
        if call.video { return "video.fill" }
        switch call.state {
        case .missed, .unanswered, .failed: return "phone.down.fill"
        default: return isOwn ? "phone.arrow.up.right" : "phone.arrow.down.left"
        }
    }

    private var iconColor: Color {
        switch call.state {
        case .missed, .failed: return SharedStyle.Colors.Status.red
        case .unanswered, .declined: return SharedStyle.Colors.Status.orange
        case .ended, .otherDevice: return SharedStyle.Colors.Elements.active
        }
    }

    private var durationText: String {
        let seconds = Int(call.durationMilliseconds / 1000)
        let minutes = seconds / 60
        let rest = seconds % 60
        if minutes >= 60 {
            return String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, rest)
        }
        return String(format: "%d:%02d", minutes, rest)
    }
}
