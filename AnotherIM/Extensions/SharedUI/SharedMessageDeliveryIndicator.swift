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
/// by the first displayed marker that covers them (HANDBOOK `<Readers>`).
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
/// as the time is: how far the other side read is the one eye's to say
/// (`ChatReadEye`), never a shade (message-row.ts `.tick`). In the chat list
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

    init(
        delivery: MessageDelivery,
        color: Color = SharedStyle.Colors.Text.sub,
        readColor: Color? = nil
    ) {
        self.delivery = delivery
        self.color = color
        self.readColor = readColor ?? color
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            checkmarks(count: 2).hidden()
            glyph
        }
        .font(SharedStyle.Fonts.sub1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(delivery.accessibilityLabel)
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

/// "Read up to here": the one eye in the chat, on the newest of our
/// messages the other side has read, right before the lock, drawn as the
/// meta line's other glyphs are, the pin and the lock (message-row.ts
/// `#readEye`; the user, 2026-10-25: "should be only ONE eye - in the last
/// read message"; 2026-11-11: "two ticks plus the eye, in same style as
/// other glyphs in chat bubble"). Which row has it is `ChatRowMarks`' to say.
///
/// In a room, how many read it follows the eye in the meta line's own
/// figures (2026-10-29: "just (eye) 10"), and the two are a control: who
/// read it shows on hovering a pointer (the system's tooltip, a Mac's or an
/// iPad's) and in the menu a click or a tap opens. A 1:1 chat's one reader
/// has no name to show: the eye stays alone.
struct ChatReadEye: View {
    let color: Color
    var readBy: ChatReadBy = .none

    var body: some View {
        if readBy.names.isEmpty {
            glyph
                .accessibilityLabel(String(localized: "Chat.message.readHere", defaultValue: "Read up to here"))
        } else {
            Menu {
                Section(readBy.title) {
                    ForEach(Array(readBy.names.enumerated()), id: \.offset) { _, name in
                        Text(name)
                    }
                }
            } label: {
                counted
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .help("\(readBy.title)\n\(readBy.names.joined(separator: ", "))")
            .accessibilityLabel(readBy.title)
            .accessibilityHint(readBy.names.joined(separator: ", "))
        }
    }

    /// The eye and how many read it, the menu's label.
    var counted: some View {
        HStack(spacing: 2) {
            glyph
            Text(readBy.count.formatted())
                .font(SharedStyle.Fonts.sub1)
                .monospacedDigit()
                .foregroundStyle(color)
                // Never "…" for a count: the meta line gives it its room.
                .fixedSize()
        }
        .contentShape(Rectangle())
    }

    private var glyph: some View {
        Image(systemName: "eye.fill")
            .font(SharedStyle.Fonts.sub1)
            .foregroundStyle(color)
    }
}
