import SwiftUI

// MARK: - State
/// An outgoing row's delivery, by anotherim-js's rule (message-row.ts
/// `deliveryStatus`, the Qt client's `fmtStatus`): `server_status` answers
/// whether the server has this exact message, and the empty string is the
/// yes -- an incoming row, a carbon, a confirmed send all carry nothing.
/// `failed` did not reach it; `pending`, `uploading` and `scheduled` are on
/// their way. Once the server has it, the peer's own word (`remote_status`:
/// a receipt, `delivered`, or a displayed marker, `read`) outranks it, being
/// the later fact. A room's rows are read too: libtacky marks ours `read`
/// by the first displayed marker that covers them (HANDBOOK `<Readers>`),
/// so a room's message of ours shows one check sent and the pair once any
/// occupant read it, Telegram's way (the user, 2026-11-18).
enum MessageDelivery: Equatable, Sendable {
    case sending
    case sent
    case delivered
    case read
    case failed

    init(serverStatus: String, remoteStatus: String) {
        switch serverStatus {
        case "failed":
            self = .failed

        case "pending", "uploading", "scheduled":
            self = .sending

        default:
            // `sent`, `delivered` and `read` in `server_status` are older
            // backends' words for the same facts; read them as such.
            if remoteStatus == "read" || remoteStatus == "displayed" || serverStatus == "read" {
                self = .read
            } else if remoteStatus == "delivered" || remoteStatus == "received" || serverStatus == "delivered" {
                self = .delivered
            } else {
                self = .sent
            }
        }
    }

    /// The tick a row carries; `nil` for none: someone else's row, a
    /// withdrawn one, a call record (chat-list.ts `tickStatus`).
    static func of(_ message: TackyMessage) -> MessageDelivery? {
        guard message.isOutgoing, !message.retracted, message.call == nil else { return nil }
        return MessageDelivery(serverStatus: message.serverStatus, remoteStatus: message.remoteStatus)
    }

    var accessibilityLabel: String {
        switch self {
        case .sending:
            return String(localized: .chatsListStatusDeliveryPending)

        case .sent:
            return String(localized: .chatsListStatusDeliverySent)

        case .delivered:
            return String(localized: .chatsListStatusDeliveryDelivered)

        case .read:
            return String(localized: "ChatsList.Status.Delivery.displayed")

        case .failed:
            return String(localized: .chatsListStatusDeliveryFailed)
        }
    }
}

// MARK: - Glyph
/// The delivery tick, as anotherim-js draws it: a clock while it goes, one
/// check for sent, the pair for delivered and for read, a red mark for a
/// send that failed. In a bubble every check is the meta line's own colour,
/// as the time is: how far a 1:1 peer read is the one eye's to say
/// (`ChatReadEye`), never a shade (message-row.ts `.tick`); a room's read
/// pair says who in its words ("Read by 3 people") and its row's menu
/// (room-views.ts `readTickLabel`). In the chat list
/// read is the pair in the accent (chat-list.ts `.tick--read`, the user,
/// 2026-10-25: "read = two colored marks (0.7.0 behaviour)").
///
/// Every state takes the pair's room, so a row neither widens nor jumps
/// when its tick moves on.
struct SharedMessageDeliveryIndicator: View {
    let delivery: MessageDelivery
    /// The checks' colour, and the clock's.
    let color: Color
    /// Read's colour: the accent in the chat list, `color` in a bubble.
    let readColor: Color
    /// A room's readers of the row, for the read pair's words.
    let readBy: ChatReadBy

    init(
        delivery: MessageDelivery,
        color: Color = SharedStyle.Colors.Text.sub,
        readColor: Color? = nil,
        readBy: ChatReadBy = .none
    ) {
        self.delivery = delivery
        self.color = color
        self.readColor = readColor ?? color
        self.readBy = readBy
    }

    /// "Read by 3 people" for a room's pair whose readers are known, else the state's own words.
    var spokenLabel: String {
        delivery == .read && !readBy.isEmpty ? readBy.title : delivery.accessibilityLabel
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            checkmarks(count: 2).hidden()
            glyph
        }
        .font(SharedStyle.Fonts.caption2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
    }

    @ViewBuilder private var glyph: some View {
        switch delivery {
        case .sending:
            Image(systemName: "clock")
                .foregroundStyle(color)

        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(SharedStyle.Colors.Status.red)

        case .sent:
            checkmarks(count: 1)
                .foregroundStyle(color)

        case .delivered:
            checkmarks(count: 2)
                .foregroundStyle(color)

        case .read:
            checkmarks(count: 2)
                .foregroundStyle(readColor)
        }
    }

    private func checkmarks(count: Int) -> some View {
        HStack(spacing: -4) {
            ForEach(0 ..< count, id: \.self) { _ in
                Image(systemName: "checkmark")
            }
        }
    }
}

/// "Read up to here": a 1:1 chat's one eye, on the newest of our messages
/// the peer has read, right before the lock, drawn as the meta line's
/// other glyphs are, the pin and the lock (message-row.ts `#readEye`; the
/// user, 2026-10-25: "should be only ONE eye - in the last read message";
/// 2026-11-11: "two ticks plus the eye, in same style as other glyphs in
/// chat bubble"). Which row has it is `ChatRowMarks`' to say. A room has
/// none: its read pairs and their menus say who (2026-11-18: "Let it work
/// like Telegram").
struct ChatReadEye: View {
    let color: Color

    var body: some View {
        Image(systemName: "eye.fill")
            .font(SharedStyle.Fonts.caption2)
            .foregroundStyle(color)
            .accessibilityLabel(String(localized: "Chat.message.readHere", defaultValue: "Read up to here"))
    }
}
