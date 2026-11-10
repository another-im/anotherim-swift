import SwiftUI

/// Our own presence and our one status (anotherim-js state/own-presence.ts
/// and views/presence-sheet.ts): the show we chose, and the status -- an
/// emoji, a text, or both -- published as the account's one status
/// (libtacky's `status set`: our XEP-0107 mood, which every device of ours
/// mirrors into its presence <status/>, so a contact sees the same words
/// whichever of our devices set them, and Gajim, Conversations, Monal and
/// the rest read them too). A server that takes no mood gets the line the
/// old way, as this device's own status. Clear status takes it back.
/// Nothing is set while the account is offline: the mood could not go
/// out, and the fallback would leave this device with a status of its own.
@MainActor
final class OwnStatusModel: ObservableObject {
    /// The shows a person can choose, in the web sheet's order (its Offline
    /// is the account's Disable here, on the same page).
    static let shows = ["available", "chat", "away", "xa", "dnd"]

    /// The emoji the sheet offers, in the order it shows them (one-status.ts `STATUS_EMOJI`).
    static let emoji = [
        "🙂", "😎", "🤔", "😴", "🤒", "🎉",
        "💼", "🏠", "🚗", "✈️", "🌴", "🏖️",
        "🍽️", "☕", "🎧", "📚", "🎮", "🏃",
        "🎄", "❤️", "🔕", "📵", "🚧", "🗓️"
    ]

    @Published private(set) var show = "available"
    @Published private(set) var emoji = ""
    @Published private(set) var text = ""
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?

    let acc: String
    private let api: () -> TackyAPI?
    private let isOnline: () async -> Bool

    init(acc: String, api: @escaping () -> TackyAPI?, isOnline: @escaping () async -> Bool = { true }) {
        self.acc = acc
        self.api = api
        self.isOnline = isOnline
    }

    /// The line the account page shows: the status, else the show in words.
    var line: String {
        let status = ChatPeerPresence.joined(emoji: emoji, text: text)
        return status.isEmpty ? Self.showText(show) : status
    }

    var hasStatus: Bool {
        !emoji.isEmpty || !text.isEmpty
    }

    /// `presence own` for the show, `status get` for our one status.
    func load() async {
        guard let api = api() else { return }
        if let own = try? await api.presenceOwn(acc), let value = own["show"].string {
            show = Self.shows.contains(value) ? value : "available"
        }
        if let one = try? await api.statusGet(acc, jid: acc), one.raw.object != nil {
            emoji = one.emoji
            text = one.text
        }
    }

    /// `status <Changed>` for us, from this device or another.
    func apply(_ event: TackyTypes.StatusChangedEvent) {
        guard (event.jid ?? "").caseInsensitiveCompare(acc) == .orderedSame else { return }
        emoji = event.emoji ?? ""
        text = event.text ?? ""
    }

    func apply(_ event: TackyTypes.PresenceOwnEvent) {
        guard let value = event.show else { return }
        show = Self.shows.contains(value) ? value : "available"
    }

    /// The one status first (our mood), then the show with the status
    /// following it (own-presence.ts `#publish`); nothing to take back
    /// sends no empty <mood/>. Shown at once, put back on a refusal; a
    /// clear the server refuses is said, since the old line still stands.
    func set(show: String, emoji: String, text: String) async -> Bool {
        guard !isWorking, let api = api() else { return false }
        guard await isOnline() else {
            errorMessage = String(localized: "Presence.offline", defaultValue: "Connect to set your status.")
            return false
        }
        let newEmoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        let newText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let had = hasStatus
        let before = (self.show, self.emoji, self.text)
        (self.show, self.emoji, self.text) = (show, newEmoji, newText)
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            if newEmoji.isEmpty, newText.isEmpty, had {
                do {
                    try await api.statusClear(acc)
                } catch {
                    // No mood taken (no PEP): the line was this device's
                    // own, which this presence takes back. A refused clear
                    // leaves the mood standing (the show went): said.
                    try await api.presenceSet(acc, show: show, ownStatus: "")
                    if let one = try? await api.statusGet(acc, jid: acc), !one.emoji.isEmpty || !one.text.isEmpty {
                        (self.emoji, self.text) = (one.emoji, one.text)
                        errorMessage = XMPPError.from(error).message
                        return false
                    }
                    return true
                }
            } else if !newEmoji.isEmpty || !newText.isEmpty {
                do {
                    try await api.statusSet(acc, emoji: newEmoji, text: newText)
                } catch {
                    // The server took no mood (no PEP, or it refused): the
                    // line is this device's own status, as it was before.
                    try await api.presenceSet(acc, show: show, ownStatus: ChatPeerPresence.joined(emoji: newEmoji, text: newText))
                    return true
                }
            }
            try await api.presenceSet(acc, show: show, ownStatus: "")
            return true
        } catch {
            (self.show, self.emoji, self.text) = before
            errorMessage = XMPPError.from(error).message
            return false
        }
    }

    /// A show in words (peer-presence.ts `showText`).
    static func showText(_ show: String) -> String {
        switch show {
        case "chat":
            return String(localized: "Presence.show.chat", defaultValue: "Free to chat")

        case "away":
            return String(localized: .contactInfoPresenceAway)

        case "xa":
            return String(localized: .contactInfoPresenceExtendedAway)

        case "dnd":
            return String(localized: .contactInfoPresenceDoNotDisturb)

        default:
            return String(localized: .contactsPresenceOnline)
        }
    }

    /// The presence dot's colour for a show, as the contacts list draws it.
    static func showColor(_ show: String) -> Color {
        switch show {
        case "chat": SharedStyle.Colors.Status.green
        case "away": SharedStyle.Colors.Status.yellow
        case "xa": SharedStyle.Colors.Status.orange
        case "dnd": SharedStyle.Colors.Status.red
        default: SharedStyle.Colors.Status.greenLight
        }
    }
}

/// The account page's row for our status: the dot of our show and the
/// line, opening the sheet.
struct OwnStatusRow: View {
    @ObservedObject var model: OwnStatusModel
    let isEnabled: Bool
    @State private var showsSheet = false

    var body: some View {
        Button {
            showsSheet = true
        } label: {
            HStack(spacing: SharedStyle.Spacing.small) {
                Circle()
                    .fill(OwnStatusModel.showColor(model.show))
                    .frame(width: 10, height: 10)
                Text(model.line)
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.placeholder)
            }
            .frame(minHeight: SharedListRowIconSize.extraSmall.size)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityIdentifier("ownStatus.row")
        .sheet(isPresented: $showsSheet) {
            OwnStatusSheet(model: model)
        }
    }
}

/// Set our status (views/presence-sheet.ts, "Your status"): one of five
/// shows, each with its dot; then the status, an emoji from the grid and a
/// text, both optional; Clear status takes it back at once.
struct OwnStatusSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: OwnStatusModel
    @State private var show: String
    @State private var emoji: String
    @State private var text: String
    @FocusState private var textFocused: Bool

    init(model: OwnStatusModel) {
        self.model = model
        _show = State(initialValue: model.show)
        _emoji = State(initialValue: model.emoji)
        _text = State(initialValue: model.text)
    }

    var body: some View {
        NavigationStack {
            Form {
                showsSection
                statusSection
                if model.hasStatus {
                    Section {
                        Button(String(localized: "Presence.clearStatus", defaultValue: "Clear status"), role: .destructive) {
                            submit(emoji: "", text: "")
                        }
                        .disabled(model.isWorking)
                    }
                }
            }
            .navigationTitle(String(localized: "Presence.yourStatus", defaultValue: "Your status"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.globalCancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Presence.set", defaultValue: "Set")) {
                        submit(emoji: emoji, text: text)
                    }
                    .disabled(model.isWorking)
                }
            }
        }
        .presentationDetents([.large])
    }

    private var showsSection: some View {
        Section {
            ForEach(OwnStatusModel.shows, id: \.self) { value in
                Button {
                    show = value
                } label: {
                    HStack(spacing: SharedStyle.Spacing.default) {
                        Circle()
                            .fill(OwnStatusModel.showColor(value))
                            .frame(width: 10, height: 10)
                        Text(OwnStatusModel.showText(value))
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                        Spacer()
                        if show == value {
                            Image(systemName: "checkmark")
                                .foregroundStyle(SharedStyle.Colors.Elements.active)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(show == value ? .isSelected : [])
            }
        }
    }

    private var statusSection: some View {
        Section {
            HStack(spacing: SharedStyle.Spacing.default) {
                Button {
                    emoji = ""
                } label: {
                    Text(emoji.isEmpty ? "🙂" : emoji)
                        .font(.title2)
                        .opacity(emoji.isEmpty ? 0.35 : 1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(emoji.isEmpty
                    ? String(localized: "Presence.noEmoji", defaultValue: "No emoji")
                    : String(localized: "Presence.removeEmoji", defaultValue: "Remove the emoji"))
                TextField(
                    String(localized: "Presence.statusPlaceholder", defaultValue: "What you are up to (optional)"),
                    text: $text
                )
                .focused($textFocused)
                .submitLabel(.done)
                .onSubmit { submit(emoji: emoji, text: text) }
                .onChange(of: text) { _, value in
                    if value.count > 200 { text = String(value.prefix(200)) }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
                ForEach(OwnStatusModel.emoji, id: \.self) { value in
                    Button {
                        emoji = emoji == value ? "" : value
                    } label: {
                        Text(value)
                            .font(.title2)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(emoji == value ? SharedStyle.Colors.Elements.active.opacity(0.18) : .clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(emoji == value ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(String(localized: "Presence.status", defaultValue: "Status"))
        } footer: {
            if let error = model.errorMessage {
                Text(error)
                    .foregroundStyle(.red)
            } else {
                Text(String(
                    localized: "Presence.status.footer",
                    defaultValue: "One status for all your devices. Every XMPP app shows it."
                ))
            }
        }
    }

    private func submit(emoji: String, text: String) {
        Task {
            if await model.set(show: show, emoji: emoji, text: text) { dismiss() }
        }
    }
}
