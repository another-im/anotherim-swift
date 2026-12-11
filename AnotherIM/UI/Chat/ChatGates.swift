import SwiftUI

/// What stands in the composer's place when nothing can be written: why, and the way on. The words over the
/// buttons, the buttons side by side while they fit, one under another when the text is large.
struct ChatGate<Buttons: View>: View {
    let text: String
    var systemImage: String?
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .accessibilityHidden(true)
                }
                Text(text)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(SharedStyle.Fonts.subheadline)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: SharedStyle.Space.x8) { buttons() }
                VStack(spacing: SharedStyle.Space.x8) { buttons() }
            }
        }
        .padding(.horizontal, SharedStyle.Space.x4)
    }
}

/// A blocked contact's: Unblock.
struct ChatBlockedGate: View {
    let onUnblock: () -> Void

    var body: some View {
        ChatGate(text: String(localized: "Chat.Error.blocked"), systemImage: "hand.raised.fill") {
            Button(String(localized: "ChatsList.actions.unblock", defaultValue: "Unblock contact"), action: onUnblock)
                .buttonStyle(.kitSecondary)
        }
    }
}

/// "Ask to be a contact before messaging": Send request unless one is out, Report… for a stranger who wrote.
struct ChatPresenceGate: View {
    let state: ChatPresenceGateState
    let name: String
    let onAsk: () -> Void
    var onReport: (() -> Void)?

    var body: some View {
        ChatGate(text: state.text(name: name)) {
            if state != .waiting {
                Button(String(localized: "Chat.presenceGate.send", defaultValue: "Send request"), action: onAsk)
                    .buttonStyle(.kitPrimary)
            }
            if let onReport {
                Button(String(localized: "Report.action", defaultValue: "Report…"), action: onReport)
                    .buttonStyle(.kitDestructive)
            }
        }
    }
}

/// A group we cannot write in: Join, Try again with another nickname, Verify…, Ask to write; a destroyed
/// group's Remove and the group its owner named. The draft under it is kept.
struct ChatRoomGate: View {
    let gate: RoomPresentation.Gate
    let onPrimary: () -> Void
    let onChangeNick: () -> Void
    let onRemove: () -> Void
    let onAltRoom: () -> Void

    var body: some View {
        ChatGate(text: gate.why) {
            switch gate.kind {
            case .destroyed(let altRoom):
                if !altRoom.isEmpty {
                    Button(String(localized: "Rooms.gate.altRoom", defaultValue: "Go to the new group"), action: onAltRoom)
                        .buttonStyle(.kitSecondary)
                }
                Button(String(localized: "Rooms.gate.remove", defaultValue: "Remove"), action: onRemove)
                    .buttonStyle(.kitDestructive)

            case .verify:
                Button(String(localized: "Rooms.gate.verifyButton", defaultValue: "Verify…"), action: onPrimary)
                    .buttonStyle(.kitPrimary)

            case .joinFailed(let failure):
                if failure.offersNickChange {
                    Button(String(localized: "Rooms.gate.changeNick", defaultValue: "Change my nickname…"), action: onChangeNick)
                        .buttonStyle(.kitSecondary)
                }
                Button(String(localized: "Rooms.gate.tryAgain", defaultValue: "Try again"), action: onPrimary)
                    .buttonStyle(.kitPrimary)

            case .notJoined:
                Button(String(localized: "Rooms.gate.join", defaultValue: "Join"), action: onPrimary)
                    .buttonStyle(.kitPrimary)

            case .visitor:
                Button(String(localized: "Rooms.gate.requestVoice", defaultValue: "Ask to write"), action: onPrimary)
                    .buttonStyle(.kitPrimary)
            }
        }
    }
}
