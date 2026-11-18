import SwiftUI

/// A notice libtacky wrote into the chat (`ChatNoticeItem`), as one muted
/// line in the history like the day separator's, so it reads as a fact about
/// the chat rather than something said. Today the one kind is
/// `omemo_session` (libtacky 1.0.0-beta4): an OMEMO 0.3 session started with
/// a device where OMEMO 2 was possible, shown so a downgrade is noticed. The
/// line is libtacky's own, in English.
struct ChatScreenRowViewNotice: View {
    let notice: ChatNoticeItem

    var body: some View {
        HStack {
            Spacer()

            Text(notice.text)
                .lineLimit(4)
                .multilineTextAlignment(.center)
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.main.opacity(0.6))
                .padding(.vertical, 4)
                .padding(.horizontal, 10)
                .materialBackground(
                    cornerRadius: SharedStyle.CornerRadius.big
                )

            Spacer()
        }
        .padding(.vertical, 6)
    }
}
