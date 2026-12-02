import SwiftUI

/// A notice libtacky wrote into the chat (`ChatNoticeItem`), as one muted
/// line in the history like the day separator's, so it reads as a fact about
/// the chat rather than something said: an OMEMO 0.3 session started where
/// OMEMO 2 was possible (`omemo_session`), a contact request and its answer,
/// a members-only room's "Anna joined" (`muc_membership`, in the app's
/// words), and any notice of a kind the app does not know, in libtacky's
/// English. Never a bubble.
struct ChatScreenRowViewNotice: View {
    let notice: ChatNoticeItem
    /// Who a notice names when it names the other side: the contact, or the room.
    var peerName = ""
    /// A pin's line goes to the pinned message.
    var onTap: (() -> Void)?

    var body: some View {
        HStack {
            Spacer()

            Text(notice.text(peerName: peerName))
                .lineLimit(4)
                .multilineTextAlignment(.center)
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.main.opacity(0.6))
                .padding(SharedStyle.Label.pill)
                .materialBackground(
                    cornerRadius: SharedStyle.CornerRadius.big
                )

            Spacer()
        }
        .padding(.vertical, SharedStyle.Space.x6)
        .contentShape(Rectangle())
        .onTapGesture { onTap?() }
        .accessibilityAddTraits(onTap == nil ? [] : .isButton)
    }
}
