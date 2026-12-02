import SwiftUI

/// Who may see and write in one channel, as one of four presets over the channel's overwrites
/// (anotherim-js protocol/mux.ts `presetOverwrites`, views/mux.ts `aim-mux-access`; mux-perm-0 §6):
/// open, announcements, one hat's wearers, private. What another client set that is none of them reads
/// "Custom" and is replaced only when a preset is picked.
enum Muc2AccessPreset: String, CaseIterable, Identifiable {
    case open, announcements, hats, `private`

    var id: String { rawValue }

    /// The built-in hats' namespace.
    static let hatPrefix = "https://ns.another.im/mux/hat/"
    static let everyone = hatPrefix + "everyone"
    static let moderator = hatPrefix + "moderator"
    static let admin = hatPrefix + "admin"

    var title: String {
        switch self {
        case .open: String(localized: "Muc2.access.open", defaultValue: "Open: every member reads and writes")
        case .announcements: String(localized: "Muc2.access.announcements", defaultValue: "Announcements: moderators write")
        case .hats: String(localized: "Muc2.access.hats", defaultValue: "One hat: only its wearers")
        case .private: String(localized: "Muc2.access.private", defaultValue: "Private: admins only")
        }
    }

    /// The entries a preset is made of.
    func entries(hat: String = "") -> [TackyTypes.MuxOverwrite] {
        switch self {
        case .open:
            []

        case .announcements:
            // everyone reads; the moderators (admins and owners wear the hat too) write
            [.init(deny: ["send"], hat: Self.everyone), .init(allow: ["send"], hat: Self.moderator)]

        case .hats:
            hat.isEmpty ? [] : [.init(deny: ["view"], hat: Self.everyone), .init(allow: ["view", "send"], hat: hat)]

        case .private:
            // seen by the admins alone (owners hold everything anyway)
            [.init(deny: ["view"], hat: Self.everyone), .init(allow: ["view", "send"], hat: Self.admin)]
        }
    }

    /// Which preset a channel's entries are, with the hat of a hat-gated one; nil for anything else.
    static func of(_ list: [TackyTypes.MuxOverwrite]) -> (preset: Muc2AccessPreset, hat: String)? {
        for preset in [Muc2AccessPreset.open, .announcements, .private] where same(list, preset.entries()) {
            return (preset, "")
        }
        if let hat = list.first(where: { ($0.hat ?? "") != everyone && sorted($0.allow) == ["send", "view"] })?.hat,
           same(list, Muc2AccessPreset.hats.entries(hat: hat)) {
            return (.hats, hat)
        }
        return nil
    }

    /// What one set sends to go from `have` to the preset: its own entries, and an empty one (removed) for
    /// every hat entry it no longer names. A member's own entry and a timed one are never the presets' to clear.
    static func change(from have: [TackyTypes.MuxOverwrite], to preset: Muc2AccessPreset, hat: String = "") -> [TackyTypes.MuxOverwrite] {
        let want = preset.entries(hat: hat).map { TackyTypes.MuxOverwrite(allow: $0.allow ?? [], deny: $0.deny ?? [], hat: $0.hat) }
        let keep = Set(want.compactMap(\.hat))
        let gone = have.compactMap { entry -> TackyTypes.MuxOverwrite? in
            guard let hat = entry.hat, !hat.isEmpty, !timed(entry), !keep.contains(hat) else { return nil }
            return TackyTypes.MuxOverwrite(allow: [], deny: [], hat: hat)
        }
        return want + gone
    }

    /// an entry that lapses; 0 is never
    private static func timed(_ entry: TackyTypes.MuxOverwrite) -> Bool { (entry.until ?? 0) != 0 }

    private static func sorted(_ list: [String]?) -> [String] { (list ?? []).sorted() }

    private static func same(_ have: [TackyTypes.MuxOverwrite], _ want: [TackyTypes.MuxOverwrite]) -> Bool {
        let live = have.filter { (!($0.allow ?? []).isEmpty || !($0.deny ?? []).isEmpty) && !timed($0) }
        guard live.count == want.count else { return false }
        return want.allSatisfy { wanted in
            live.contains { $0.hat == wanted.hat && ($0.jid ?? "").isEmpty && sorted($0.allow) == sorted(wanted.allow) && sorted($0.deny) == sorted(wanted.deny) }
        }
    }
}

struct Muc2ChannelAccessSheet: View {
    @Environment(\.dismiss) private var dismiss
    let api: TackyAPI?
    let owner: BareJID
    let room: String
    let channel: String
    let channelName: String

    @State private var have: TackyTypes.MuxOverwrites?
    @State private var picked: Muc2AccessPreset?
    @State private var hat = ""
    @State private var was: (preset: Muc2AccessPreset?, hat: String) = (nil, "")
    @State private var hats: [TackyTypes.MuxHat] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if have == nil, error == nil {
                    SharedSection { ProgressView() }
                } else {
                    SharedSection(String(localized: "Muc2.access.who", defaultValue: "Who can see and write")) {
                        Picker(String(localized: "Muc2.access.who", defaultValue: "Who can see and write"), selection: Binding(
                            get: { picked?.rawValue ?? "custom" },
                            set: { value in
                                picked = Muc2AccessPreset(rawValue: value)
                                if picked == .hats, hat.isEmpty { hat = hats.first?.uri ?? "" }
                            }
                        )) {
                            ForEach(Muc2AccessPreset.allCases) { preset in
                                Text(preset.title).tag(preset.rawValue)
                                    .selectionDisabled(preset == .hats && hats.isEmpty)
                            }
                            if was.preset == nil {
                                Text(String(localized: "Muc2.access.custom", defaultValue: "Custom")).tag("custom")
                                    .selectionDisabled()
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        if picked == .hats {
                            Picker(String(localized: "Muc2.access.hat", defaultValue: "Hat"), selection: $hat) {
                                ForEach(hats, id: \.uri) { hat in
                                    Text(hat.title).tag(hat.uri)
                                }
                            }
                        }
                    }
                }
                if let error {
                    Text(error)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                }
            }
            .navigationTitle(channelName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: .globalCancel)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Muc2.access.save", defaultValue: "Save"), action: save)
                        .disabled(!canSave)
                }
            }
        }
        .task { await load() }
    }

    private var canSave: Bool {
        guard !busy, have != nil, let picked else { return false }
        if picked == .hats, hat.isEmpty { return false }
        return picked != was.preset || (picked == .hats && hat != was.hat)
    }

    private func load() async {
        guard let api else { return }
        do {
            let read = try await api.muc2Overwrites(owner.rawValue, channel: channel)
            have = read
            let found = Muc2AccessPreset.of(read.overwrites)
            picked = found?.preset
            hat = found?.hat ?? ""
            was = (found?.preset, found?.hat ?? "")
        } catch {
            self.error = XMPPError.from(error).message
        }
        // the room's own hats, not the built-in ones
        hats = ((try? await api.muc2Hats(owner.rawValue, room: room)) ?? []).filter { !$0.uri.hasPrefix(Muc2AccessPreset.hatPrefix) }
    }

    private func save() {
        guard let api, let have, let picked else { return }
        let entries = Muc2AccessPreset.change(from: have.overwrites, to: picked, hat: hat)
        guard !entries.isEmpty else {
            dismiss()
            return
        }
        busy = true
        error = nil
        Task {
            do {
                _ = try await api.muc2SetOverwrites(owner.rawValue, channel: channel, overwrites: entries, version: have.version)
                dismiss()
            } catch {
                self.error = XMPPError.from(error).message
            }
            busy = false
        }
    }
}
