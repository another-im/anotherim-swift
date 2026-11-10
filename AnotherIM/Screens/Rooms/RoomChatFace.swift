import Foundation

/// What the chat screen draws from its room: the header's name and line,
/// the gate or the composer, the banner, the call button, the padlock, the
/// CAPTCHA sheet and the one-time lines it shows. The chat's model redraws
/// the screen when this changes and not otherwise (`ChatViewModel`), so a
/// presence storm in a big room, which the members page draws, does not
/// redraw the chat behind it (GROUPCHATS-SPEC.md §0). A room value the
/// chat screen starts to draw belongs here too.
struct RoomChatFace: Equatable {
    let title: String
    let subtitle: String
    let typists: [String]
    let gate: RoomPresentation.Gate?
    let banner: RoomPresentation.Banner?
    let isOnline: Bool
    /// Our nick, role and affiliation: the mention picker, the call button
    /// and what the cells offer (moderation) follow it.
    let me: RoomSelf
    let call: RoomCallState
    let omemo: TackyTypes.OmemoRoomStatus?
    let hasCaptcha: Bool
    let isCaptchaHidden: Bool
    let lastError: String?
    let toast: String?
    let didForget: Bool
}

extension RoomViewModel {
    var chatFace: RoomChatFace {
        RoomChatFace(
            title: title,
            subtitle: subtitle,
            typists: state.typingNicks(now: now),
            gate: gate,
            banner: banner,
            isOnline: isOnline,
            me: state.me,
            call: state.call,
            omemo: state.omemo,
            hasCaptcha: captcha != nil,
            isCaptchaHidden: isCaptchaHidden,
            lastError: lastError,
            toast: toast,
            didForget: didForget
        )
    }
}
