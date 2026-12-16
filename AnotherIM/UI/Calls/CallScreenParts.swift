import SwiftUI

/// The call's phase in words, or its time once live: only then it ticks, on the call's whole seconds, and only this
/// label is drawn again.
struct CallStatusLabel: View {
    let call: CallSnapshot

    var body: some View {
        if call.phase == .live, call.connectedAt != nil {
            TimelineView(.periodic(from: call.lastWholeSecond(at: .now), by: 1)) { context in
                Text(call.status(at: context.date))
            }
        } else {
            Text(call.status(at: .now))
        }
    }
}

extension CallSnapshot {
    func status(at date: Date) -> String {
        switch phase {
        case .placing: String(localized: .callStatusCalling)
        case .ringingOut: String(localized: .callStatusRinging)
        case .ringingIn: String(localized: .callStatusIncoming)
        case .connecting: String(localized: .callStatusConnecting)
        case .live: duration(to: date)
        case let .ended(end): end.words
        }
    }

    /// where the time ticks from: the call's whole seconds, not the moment the label came
    func lastWholeSecond(at date: Date) -> Date {
        guard let connectedAt else { return date }
        return connectedAt.addingTimeInterval(max(0, date.timeIntervalSince(connectedAt)).rounded(.down))
    }

    private func duration(to end: Date) -> String {
        guard let connectedAt else { return String(localized: .callStatusActive) }
        let seconds = max(0, Int(end.timeIntervalSince(connectedAt)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    var end: CallEnd? {
        if case let .ended(end) = phase { return end }
        return nil
    }

    /// either side's video while the call goes on: the screen's video look, its light status bar. an ended call shows
    /// its end on the peer's colour
    var showsVideoLook: Bool {
        isLive && videoInPlay
    }

    /// what the peer says of its side, in a few words; nil when it sends as usual
    var peerNote: String? {
        if peerMedia.held {
            return peerPauseNote
        }
        let parts = [peerPauseNote, peerMedia.audioMuted ? String(localized: "Call.peer.muted", defaultValue: "Microphone off") : nil]
        let note = parts.compactMap(\.self)
        return note.isEmpty ? nil : note.joined(separator: " · ")
    }

    /// why the peer's video does not show, for the system's picture in picture: a hold, or their camera paused; the
    /// microphone is the screen's to say
    var peerPauseNote: String? {
        if peerMedia.held {
            return String(localized: "Call.peer.held", defaultValue: "On hold")
        }
        return peerMedia.sendsVideo && peerMedia.videoMuted ? String(localized: "Call.peer.videoPaused", defaultValue: "Video paused") : nil
    }

    /// a call we placed and did not end ourselves may be placed again
    var offersRetry: Bool {
        guard let end else { return false }
        return direction == .outgoing && end.outcome != .ended
    }
}

extension CallEnd {
    /// the end in the app's words, from the backend's outcome
    var words: String {
        if failed {
            return reason.localizedCaseInsensitiveContains("media path")
                ? String(localized: .callFinishConnectivity)
                : String(localized: .callFinishApplication)
        }
        return switch outcome {
        case .ended, .unknown: String(localized: .callFinishEnded)
        case .declined: String(localized: .callFinishDeclined)
        case .unanswered: String(localized: .callFinishTimeout)
        case .missed: String(localized: .callFinishCancelled)
        case .otherDevice: String(localized: .callFinishAnsweredElsewhere)
        case .failed: String(localized: .callFinishApplication)
        }
    }
}

// MARK: - Security

extension CallSecurity {
    /// the row is there once the call has its emoji or an OMEMO seal
    var shows: Bool {
        !sas.isEmpty || encryption == "omemo"
    }

    var verdict: String {
        switch trust {
        case "trusted": String(localized: "Call.security.trusted", defaultValue: "Verified with a trusted OMEMO key")
        case "undecided": String(localized: "Call.security.undecided", defaultValue: "Encrypted; the OMEMO key is not verified yet")
        default: String(localized: "Call.security.untrusted", defaultValue: "Encrypted; the OMEMO key is \(trust.isEmpty ? "of unknown trust" : trust)")
        }
    }

    /// the verdict and the emoji's names (the emoji themselves where a gateway's have no names), for VoiceOver
    var words: String {
        var words: [String] = []
        if encryption == "omemo" {
            words.append(verdict)
        }
        if !sas.isEmpty {
            let names = sas.map { $0.name.isEmpty ? $0.emoji : $0.name }
            words.append(String(localized: "Call.security.sasAccessibility", defaultValue: "Security emoji: \(names.joined(separator: ", "))"))
        }
        return words.joined(separator: ". ")
    }
}

/// The lock and the emoji both ends derive from the two DTLS fingerprints, in a small row on a wash; a tap opens
/// `CallSecurityCard`. The emoji are pictures: past the first accessibility size they grow no further here, the
/// card shows them large.
struct CallSecurityKey: View {
    let security: CallSecurity
    let ink: Color
    let wash: Color
    var emojiFont = SharedStyle.Fonts.callout
    var spacing = SharedStyle.Space.x4
    let expand: () -> Void
    @State private var rowHeight: CGFloat = 0

    var body: some View {
        Button(action: expand) {
            HStack(spacing: spacing) {
                if security.encryption == "omemo" {
                    Image(systemName: "lock.fill")
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(ink.opacity(0.8))
                }
                ForEach(Array(security.sas.enumerated()), id: \.offset) { _, entry in
                    Text(entry.emoji)
                        .font(emojiFont)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(SharedStyle.Label.pill)
            .background(wash, in: Capsule())
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeight = $0 }
            .padding(.vertical, touchOutset)
            .contentShape(Rectangle())
            .padding(.vertical, -touchOutset)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(security.words)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(String(localized: "Call.security.expandHint", defaultValue: "Shows the emoji larger and how to compare them"))
    }

    /// the touch reaches the standard hit target's height around the row, which keeps its own
    private var touchOutset: CGFloat {
        max(0, (SharedStyle.Size.hitTarget - rowHeight) / 2)
    }
}

/// The emoji large, their names, the key's verdict and how to compare them, over a plain dark wash that stays dark
/// in both themes (no material: it would be drawn again with every frame of the video under it), scrolling where it
/// does not fit. A tap anywhere closes it.
struct CallSecurityCard: View {
    let security: CallSecurity
    let name: String
    /// the screen's safe area, which the call's screen draws under
    let insets: EdgeInsets
    let collapse: () -> Void

    var body: some View {
        ZStack {
            SharedStyle.Colors.OverMedia.shade.opacity(0.6)
            ViewThatFits(in: .vertical) {
                panel
                ScrollView {
                    panel
                }
            }
            .padding(.top, insets.top)
            .padding(.bottom, insets.bottom)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: collapse)
    }

    private var compare: String {
        String(localized: "Call.security.compare", defaultValue: "Compare these with \(name). If they differ, someone is between you")
    }

    private var panel: some View {
        VStack(spacing: SharedStyle.Space.x16) {
            ViewThatFits(in: .horizontal) {
                emojiRow(spacing: SharedStyle.Space.x12)
                emojiRow(spacing: SharedStyle.Space.x4)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SharedStyle.Space.x4), count: 4), spacing: SharedStyle.Space.x12) {
                    emojiCells
                }
            }
            if security.encryption == "omemo" {
                Label(security.verdict, systemImage: "lock.fill")
                    .font(SharedStyle.Fonts.footnote)
                    .multilineTextAlignment(.center)
            }
            if !security.sas.isEmpty {
                Text(compare)
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.OverMedia.ink.opacity(0.8))
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(SharedStyle.Colors.OverMedia.ink)
        .padding(SharedStyle.Space.x20)
        .background(
            SharedStyle.Colors.OverMedia.shade.opacity(0.5),
            in: RoundedRectangle(cornerRadius: SharedStyle.Radius.panel, style: .continuous)
        )
        .padding(.horizontal, SharedStyle.Space.x16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(security.sas.isEmpty ? security.words : "\(security.words). \(compare)")
        .accessibilityAddTraits([.isModal, .isButton])
        .accessibilityHint(String(localized: "Call.security.collapseHint", defaultValue: "Hides the explanation"))
        .accessibilityAction(.default, collapse)
        .accessibilityAction(.escape, collapse)
    }

    private func emojiRow(spacing: CGFloat) -> some View {
        HStack(alignment: .top, spacing: spacing) {
            emojiCells
        }
    }

    private var emojiCells: some View {
        ForEach(Array(security.sas.enumerated()), id: \.offset) { _, entry in
            VStack(spacing: SharedStyle.Space.x4) {
                Text(entry.emoji)
                    .font(SharedStyle.Fonts.largeTitle)
                if !entry.name.isEmpty {
                    Text(entry.name)
                        .font(SharedStyle.Fonts.caption2)
                        .foregroundStyle(SharedStyle.Colors.OverMedia.ink.opacity(0.8))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }
}

/// The peer's picture in a circle, or their letter on their colour; the call's screen and the system's picture in
/// picture show it.
struct CallPeerPicture: View {
    let avatars: AvatarService
    let peer: BareJID
    let account: BareJID
    let name: String
    let size: CGFloat
    @ObservedObject private var slot: AvatarSlot

    init(avatars: AvatarService, peer: BareJID, account: BareJID, name: String, size: CGFloat) {
        self.avatars = avatars
        self.peer = peer
        self.account = account
        self.name = name
        self.size = size
        _slot = ObservedObject(wrappedValue: avatars.slot(for: peer, account: account))
    }

    var body: some View {
        Group {
            if let picture = avatars.image(for: peer, account: account) {
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                SharedLetterAvatarView(jid: peer, size: size, letterSource: name)
            }
        }
        .accessibilityHidden(true)
        .task(id: peer) {
            await avatars.watch(peer, account: account)
        }
    }
}
