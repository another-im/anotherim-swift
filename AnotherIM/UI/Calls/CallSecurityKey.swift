import SwiftUI

/// How the peer's DTLS fingerprint reached us, and the emoji both ends derive from the two fingerprints: read aloud
/// and compared, they catch a fingerprint swapped on the way whatever the seal (`calls Security`). On the call's
/// screen a small row, the lock and the emoji; a tap opens `CallSecurityCard`.
struct CallSecurityKey: View {
    let call: ActiveCall
    let tint: Color
    let expand: () -> Void
    @State private var rowHeight: CGFloat = 0

    var body: some View {
        if call.showsSecurity {
            Button(action: expand) {
                HStack(spacing: SharedStyle.Space.x4) {
                    if call.encryption == "omemo" {
                        Image(systemName: "lock.fill")
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(tint.opacity(0.72))
                    }
                    ForEach(Array(call.sas.enumerated()), id: \.offset) { _, entry in
                        Text(entry.emoji)
                            .font(SharedStyle.Fonts.callout)
                    }
                }
                .padding(SharedStyle.Label.pill)
                .background(tint.opacity(0.12), in: Capsule())
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeight = $0 }
                .padding(.vertical, touchOutset)
                .contentShape(Rectangle())
                .padding(.vertical, -touchOutset)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(call.securityWords)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(String(localized: "Call.security.expandHint", defaultValue: "Shows the emoji larger and how to compare them"))
        }
    }

    /// the touch reaches the standard hit target's height around the row, which keeps its own
    private var touchOutset: CGFloat {
        max(0, (SharedStyle.Size.hitTarget - rowHeight) / 2)
    }
}

/// The emoji large, their names, the key's verdict and how to compare them, over a plain dark wash (no material: it
/// would be drawn again with every frame of the video under it), scrolling where it does not fit. A tap anywhere
/// closes it.
struct CallSecurityCard: View {
    let call: ActiveCall
    /// the screen's safe area, which the call's screen draws under
    let insets: EdgeInsets
    let collapse: () -> Void

    var body: some View {
        ZStack {
            SharedStyle.Colors.Shape.black.opacity(0.6)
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

    private var panel: some View {
        VStack(spacing: SharedStyle.Space.x16) {
            ViewThatFits(in: .horizontal) {
                emojiRow(spacing: SharedStyle.Space.x12)
                emojiRow(spacing: SharedStyle.Space.x4)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SharedStyle.Space.x4), count: 4), spacing: SharedStyle.Space.x12) {
                    emojiCells
                }
            }
            if call.encryption == "omemo" {
                Label(call.verdictText, systemImage: "lock.fill")
                    .font(SharedStyle.Fonts.footnote)
                    .multilineTextAlignment(.center)
            }
            if !call.sas.isEmpty {
                Text(String(localized: "Call.security.compare", defaultValue: "Compare these with \(call.name). If they differ, someone is between you"))
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Shape.white.opacity(0.72))
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(SharedStyle.Colors.Shape.white)
        .padding(SharedStyle.Space.x20)
        .background(
            SharedStyle.Colors.Shape.black.opacity(0.5),
            in: RoundedRectangle(cornerRadius: SharedStyle.Radius.panel, style: .continuous)
        )
        .padding(.horizontal, SharedStyle.Space.x16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cardWords)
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
        ForEach(Array(call.sas.enumerated()), id: \.offset) { _, entry in
            VStack(spacing: SharedStyle.Space.x4) {
                Text(entry.emoji)
                    .font(SharedStyle.Fonts.largeTitle)
                if !entry.name.isEmpty {
                    Text(entry.name)
                        .font(SharedStyle.Fonts.caption2)
                        .foregroundStyle(SharedStyle.Colors.Shape.white.opacity(0.72))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }

    private var cardWords: String {
        var words = [call.securityWords]
        if !call.sas.isEmpty {
            words.append(String(localized: "Call.security.compare", defaultValue: "Compare these with \(call.name). If they differ, someone is between you"))
        }
        return words.joined(separator: ". ")
    }
}

extension ActiveCall {
    /// the row is there once the call has its emoji or an OMEMO seal
    var showsSecurity: Bool {
        isLive && (!sas.isEmpty || encryption == "omemo")
    }

    var verdictText: String {
        switch trust {
        case "trusted": String(localized: "Call.security.trusted", defaultValue: "Verified with a trusted OMEMO key")
        case "undecided": String(localized: "Call.security.undecided", defaultValue: "Encrypted; the OMEMO key is not verified yet")
        default: String(localized: "Call.security.untrusted", defaultValue: "Encrypted; the OMEMO key is \(trust.isEmpty ? "of unknown trust" : trust)")
        }
    }

    /// the verdict and the emoji's names (the emoji themselves where a gateway's have no names), for VoiceOver
    var securityWords: String {
        var words: [String] = []
        if encryption == "omemo" {
            words.append(verdictText)
        }
        if !sas.isEmpty {
            let names = sas.map { $0.name.isEmpty ? $0.emoji : $0.name }
            words.append(String(localized: "Call.security.sasAccessibility", defaultValue: "Security emoji: \(names.joined(separator: ", "))"))
        }
        return words.joined(separator: ". ")
    }
}
