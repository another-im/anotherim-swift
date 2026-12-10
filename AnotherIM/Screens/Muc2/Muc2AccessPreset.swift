import Foundation

/// Who may see and write in one channel, as one of four presets over the channel's overwrites
/// (anotherim-js protocol/mux.ts `presetOverwrites`, views/mux.ts `aim-mux-access`; mux-perm-0 §6):
/// open, announcements, one hat's wearers, private. What another client set that is none of them reads
/// "Custom" and is replaced only when a preset is picked.
enum Muc2AccessPreset: String, CaseIterable, Identifiable {
    case open, announcements, hats, `private`

    var id: String { rawValue }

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
            [.init(deny: ["send"], hat: Muc2Hat.everyone), .init(allow: ["send"], hat: Muc2Hat.moderator)]

        case .hats:
            hat.isEmpty ? [] : [.init(deny: ["view"], hat: Muc2Hat.everyone), .init(allow: ["view", "send"], hat: hat)]

        case .private:
            // seen by the admins alone (owners hold everything anyway)
            [.init(deny: ["view"], hat: Muc2Hat.everyone), .init(allow: ["view", "send"], hat: Muc2Hat.admin)]
        }
    }

    /// Which preset a channel's entries are, with the hat of a hat-gated one; nil for anything else.
    static func of(_ list: [TackyTypes.MuxOverwrite]) -> (preset: Muc2AccessPreset, hat: String)? {
        for preset in [Muc2AccessPreset.open, .announcements, .private] where same(list, preset.entries()) {
            return (preset, "")
        }
        if let hat = list.first(where: { ($0.hat ?? "") != Muc2Hat.everyone && sorted($0.allow) == ["send", "view"] })?.hat,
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
