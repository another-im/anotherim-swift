import SwiftUI

/// A rule list's words and edits: who a hat is, what a level reads, one rule in place of another.
enum Muc2DefaultRules {
    static let hatPrefix = "https://ns.another.im/mux/hat/"
    static let everyone = hatPrefix + "everyone"
    /// The built-in hats a rule may name, in the order offered; the room's own follow.
    static let builtIn = ["everyone", "member", "moderator", "admin"].map { hatPrefix + $0 }
    static let levels = ["all", "mentions", "none"]
    static let joinModels = ["open", "knock", "invite", "closed"]
    /// The room says it keeps rules (mux-0 default subscriptions).
    static let feature = "https://ns.another.im/mux/0#default-subscriptions"

    static func level(_ level: String) -> String {
        switch level {
        case "all": String(localized: "Muc2.defaults.all", defaultValue: "All messages")
        case "mentions": String(localized: "Muc2.defaults.mentions", defaultValue: "Mentions")
        default: String(localized: "Muc2.defaults.none", defaultValue: "Nothing")
        }
    }

    static func hat(_ uri: String, own: [TackyTypes.Hat]) -> String {
        switch uri {
        case hatPrefix + "everyone": String(localized: "Muc2.defaults.everyone", defaultValue: "Everyone")
        case hatPrefix + "member": String(localized: "Muc2.defaults.members", defaultValue: "Members")
        case hatPrefix + "moderator": String(localized: "Muc2.defaults.moderators", defaultValue: "Moderators")
        case hatPrefix + "admin": String(localized: "Muc2.defaults.admins", defaultValue: "Admins")
        case hatPrefix + "owner": String(localized: "Muc2.defaults.owners", defaultValue: "Owners")
        default: own.first(where: { $0.uri == uri })?.title ?? uri
        }
    }

    static func joinModel(_ model: String) -> String {
        switch model {
        case "open": String(localized: "Muc2.settings.open", defaultValue: "Anyone can join")
        case "knock": String(localized: "Muc2.settings.knock", defaultValue: "Ask to join")
        case "closed": String(localized: "Muc2.settings.closed", defaultValue: "Closed")
        default: String(localized: "Muc2.settings.invite", defaultValue: "Invite only")
        }
    }

    /// The list with `rule` in place of the one for its hat and category, or added at the end.
    static func with(_ rules: [TackyTypes.MuxDefaultRule], _ rule: TackyTypes.MuxDefaultRule) -> [TackyTypes.MuxDefaultRule] {
        let key = { (rule: TackyTypes.MuxDefaultRule) in "\(rule.hat)\n\(rule.category ?? "")" }
        guard let index = rules.firstIndex(where: { key($0) == key(rule) }) else { return rules + [rule] }
        var out = rules
        out[index] = rule
        return out
    }
}

/// The room's own settings (manage-room) and its default notifications (manage-channels or manage-room).
struct Muc2RoomSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: Muc2Store
    let api: TackyAPI?
    let owner: BareJID
    let room: String

    @State private var name = ""
    @State private var about = ""
    @State private var listed = false
    @State private var model = "invite"
    @State private var guests = false
    @State private var saving = false
    @State private var rules: TackyTypes.MuxDefaultSubscriptions?
    @State private var newHat = Muc2DefaultRules.everyone
    @State private var newCategory = ""
    @State private var newLevel = "all"
    @State private var busy = false
    @State private var error: String?

    private var info: TackyTypes.MuxRoom? { store.room(owner, room) }
    private func can(_ permission: String) -> Bool { store.can(owner, room, permission) == true }
    private var roomFields: Bool { can("manage-room") }
    private var hasDefaults: Bool {
        (info?.features ?? []).contains(Muc2DefaultRules.feature) && (roomFields || can("manage-channels"))
    }
    private var ownHats: [TackyTypes.Hat] {
        (info?.hats ?? []).filter { !$0.uri.hasPrefix(Muc2DefaultRules.hatPrefix) }
    }
    private var guestsAllowed: Bool {
        let domain = room.split(separator: "@").last.map(String.init) ?? ""
        let policy = store.services(owner)?.first(where: { $0.jid.lowercased() == domain })?.policy
        return !(policy?.anonymousUsers ?? "").isEmpty
    }
    private var categories: [String] {
        Set((store.channels(owner, room) ?? []).filter { ($0.kind ?? "text") == "text" }.compactMap { $0.category.flatMap { $0.isEmpty ? nil : $0 } }).sorted()
    }

    var body: some View {
        NavigationStack {
            Form {
                if roomFields { fields }
                if hasDefaults { defaults }
                if let error {
                    Text(error)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                }
            }
            .navigationTitle(String(localized: "Muc2.settings.title", defaultValue: "Room settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if roomFields {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(.globalCancel) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Muc2.settings.save", defaultValue: "Save"), action: save)
                            .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(.globalOk) { dismiss() }
                    }
                }
            }
        }
        .onAppear(perform: fill)
        .task { await loadRules() }
    }

    @ViewBuilder private var fields: some View {
        SharedSection(String(localized: "Muc2.settings.name", defaultValue: "Name")) {
            TextField(String(localized: "Muc2.settings.name", defaultValue: "Name"), text: $name)
        }
        SharedSection(String(localized: "Muc2.settings.description", defaultValue: "Description")) {
            TextField(String(localized: "Muc2.settings.optional", defaultValue: "Optional"), text: $about, axis: .vertical)
        }
        SharedSection {
            Picker(String(localized: "Muc2.settings.whoJoins", defaultValue: "Who can join"), selection: $model) {
                ForEach(Muc2DefaultRules.joinModels, id: \.self) { Text(Muc2DefaultRules.joinModel($0)).tag($0) }
            }
            Toggle(String(localized: "Muc2.settings.listed", defaultValue: "Listed on the server"), isOn: $listed)
            if guestsAllowed {
                Toggle(String(localized: "Muc2.settings.guests", defaultValue: "Guests can join"), isOn: $guests)
            }
        }
    }

    @ViewBuilder private var defaults: some View {
        let list = rules?.rules ?? []
        SharedSection(String(localized: "Muc2.defaults.title", defaultValue: "Default notifications")) {
            if rules == nil {
                ProgressView()
            } else if list.isEmpty {
                Text(String(localized: "Muc2.defaults.empty", defaultValue: "No rules yet"))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            ForEach(Array(list.enumerated()), id: \.offset) { index, rule in
                Picker(selection: Binding(
                    get: { rule.level },
                    set: { level in
                        saveRules(Muc2DefaultRules.with(list, TackyTypes.MuxDefaultRule(category: rule.category, hat: rule.hat, level: level)))
                    }
                )) {
                    ForEach(Muc2DefaultRules.levels, id: \.self) { Text(Muc2DefaultRules.level($0)).tag($0) }
                } label: {
                    Text(ruleLabel(rule))
                        .lineLimit(1)
                }
                .disabled(busy)
                .swipeActions {
                    // not destructive: that removes the row before the room has answered
                    Button(String(localized: "Muc2.defaults.remove", defaultValue: "Remove")) {
                        saveRules(list.enumerated().filter { $0.offset != index }.map(\.element))
                    }
                    .tint(SharedStyle.Colors.Status.red)
                }
            }
        }
        SharedSection(String(localized: "Muc2.defaults.new", defaultValue: "New rule")) {
            Picker(String(localized: "Muc2.defaults.who", defaultValue: "Who"), selection: $newHat) {
                ForEach(Muc2DefaultRules.builtIn + ownHats.map(\.uri), id: \.self) { Text(Muc2DefaultRules.hat($0, own: ownHats)).tag($0) }
            }
            Picker(String(localized: "Muc2.defaults.where", defaultValue: "Channels"), selection: $newCategory) {
                Text(String(localized: "Muc2.defaults.allChannels", defaultValue: "All channels")).tag("")
                ForEach(categories, id: \.self) { Text($0).tag($0) }
            }
            Picker(String(localized: "Muc2.defaults.level", defaultValue: "Level"), selection: $newLevel) {
                ForEach(Muc2DefaultRules.levels, id: \.self) { Text(Muc2DefaultRules.level($0)).tag($0) }
            }
            Button(String(localized: "Muc2.defaults.add", defaultValue: "Add"), systemImage: "plus") {
                saveRules(Muc2DefaultRules.with(list, TackyTypes.MuxDefaultRule(
                    category: newCategory.isEmpty ? nil : newCategory, hat: newHat, level: newLevel
                )))
            }
            .disabled(busy || rules == nil)
        }
    }

    private func ruleLabel(_ rule: TackyTypes.MuxDefaultRule) -> String {
        let channels = (rule.category ?? "").isEmpty
            ? String(localized: "Muc2.defaults.allChannels", defaultValue: "All channels")
            : rule.category ?? ""
        return "\(Muc2DefaultRules.hat(rule.hat, own: ownHats)) · \(channels)"
    }

    private func fill() {
        name = info?.name ?? ""
        about = info?.description ?? ""
        listed = info?.public == true
        model = Muc2DefaultRules.joinModels.contains(info?.joinModel ?? "") ? info?.joinModel ?? "invite" : "invite"
        guests = info?.guests == true
    }

    private func loadRules() async {
        guard hasDefaults, let api else { return }
        do {
            rules = try await api.muc2DefaultRules(owner.rawValue, room: room)
        } catch {
            self.error = XMPPError.from(error).message
        }
    }

    private func saveRules(_ list: [TackyTypes.MuxDefaultRule]) {
        guard let api, let version = rules?.version else { return }
        busy = true
        error = nil
        Task {
            do {
                rules = try await api.muc2SetDefaultRules(owner.rawValue, room: room, rules: list, version: version)
            } catch {
                self.error = XMPPError.from(error).message
                // someone else's change may have come first
                await loadRules()
            }
            busy = false
        }
    }

    private func save() {
        guard let api else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let text = about.trimmingCharacters(in: .whitespacesAndNewlines)
        let changedName = trimmed != (info?.name ?? "") ? trimmed : nil
        let changedAbout = text != (info?.description ?? "") ? text : nil
        let changedListed = listed != (info?.public == true) ? listed : nil
        let changedModel = model != (info?.joinModel ?? "") ? model : nil
        let changedGuests = guests != (info?.guests == true) ? guests : nil
        guard changedName != nil || changedAbout != nil || changedListed != nil || changedModel != nil || changedGuests != nil else {
            dismiss()
            return
        }
        saving = true
        error = nil
        Task {
            do {
                try await api.muc2UpdateRoom(
                    owner.rawValue, room: room, name: changedName, description: changedAbout,
                    isPublic: changedListed, joinModel: changedModel, guests: changedGuests
                )
                _ = await store.refreshRoom(owner, room)
                dismiss()
            } catch {
                self.error = XMPPError.from(error).message
            }
            saving = false
        }
    }
}
