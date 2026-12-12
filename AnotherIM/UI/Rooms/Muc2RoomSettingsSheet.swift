import SwiftUI

/// A room with channels' settings (style guide 4в30): its name, its words, who can join, listed or not, guests
/// (manage-room); and the rules of what reaches a member by default (manage-channels or manage-room), a rule a
/// picker row "who · where" with its level, removed by a swipe, a new one by three pickers and Add.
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
    @State private var newHat = Muc2Hat.everyone
    @State private var newCategory = ""
    @State private var newLevel = "all"
    @State private var busy = false
    @State private var error: String?

    private var info: TackyTypes.MuxRoom? { store.room(owner, room) }
    private var abilities: Muc2Abilities { store.abilities(owner, room) }
    private var roomFields: Bool { abilities.can("manage-room") }
    private var hasDefaults: Bool { abilities.editsDefaults }
    private var ownHats: [TackyTypes.Hat] {
        (info?.hats ?? []).filter { !Muc2Hat.isBuiltIn($0.uri) }
    }
    private var guestsAllowed: Bool {
        let domain = JIDText.domain(room)
        let policy = store.services(owner)?.first(where: { $0.jid.lowercased() == domain })?.policy
        return !(policy?.anonymousUsers ?? "").isEmpty
    }
    private var categories: [String] {
        Set((store.channels(owner, room) ?? []).filter { ($0.kind ?? "text") == "text" }.compactMap { $0.category.flatMap { $0.isEmpty ? nil : $0 } }).sorted()
    }

    var body: some View {
        KitFormSheet(
            title: String(localized: "Muc2.settings.title", defaultValue: "Room settings"),
            confirmTitle: roomFields ? String(localized: "Muc2.settings.save", defaultValue: "Save") : String(localized: .globalOk),
            canConfirm: !roomFields || !name.trimmingCharacters(in: .whitespaces).isEmpty,
            isWorking: saving,
            error: error,
            onCancel: roomFields ? { dismiss() } : nil,
            onConfirm: { if roomFields { save() } else { dismiss() } },
            content: {
                if roomFields { fields }
                if hasDefaults { defaults }
            }
        )
        .onAppear(perform: fill)
        .task { await loadRules() }
    }

    @ViewBuilder private var fields: some View {
        KitSection(title: String(localized: "Muc2.settings.name", defaultValue: "Name")) {
            TextField(String(localized: "Muc2.settings.name", defaultValue: "Name"), text: $name)
                .font(SharedStyle.Fonts.body)
        }
        KitSection(title: String(localized: "Muc2.settings.description", defaultValue: "Description")) {
            TextField(String(localized: "Muc2.settings.optional", defaultValue: "Optional"), text: $about, axis: .vertical)
                .font(SharedStyle.Fonts.body)
                .lineLimit(1 ... 6)
        }
        Section {
            KitPickerRow(
                title: String(localized: "Muc2.settings.whoJoins", defaultValue: "Who can join"),
                value: Muc2DefaultRules.joinModel(model),
                selection: $model,
                leading: { EmptyView() },
                options: {
                    ForEach(Muc2DefaultRules.joinModels, id: \.self) { Text(Muc2DefaultRules.joinModel($0)).tag($0) }
                }
            )
            KitToggleRow(title: String(localized: "Muc2.settings.listed", defaultValue: "Listed on the server"), isOn: $listed)
            if guestsAllowed {
                KitToggleRow(title: String(localized: "Muc2.settings.guests", defaultValue: "Guests can join"), isOn: $guests)
            }
        }
    }

    @ViewBuilder private var defaults: some View {
        let list = rules?.rules ?? []
        KitSection(title: String(localized: "Muc2.defaults.title", defaultValue: "Default notifications")) {
            if rules == nil {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if list.isEmpty {
                Text(String(localized: "Muc2.defaults.empty", defaultValue: "No rules yet"))
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            ForEach(Array(list.enumerated()), id: \.offset) { index, rule in
                KitPickerRow(
                    title: ruleLabel(rule),
                    value: Muc2Level.title(rule.level),
                    selection: Binding(
                        get: { rule.level },
                        set: { level in
                            saveRules(Muc2DefaultRules.with(list, TackyTypes.MuxDefaultRule(category: rule.category, hat: rule.hat, level: level)))
                        }
                    ),
                    leading: { EmptyView() },
                    options: { levels }
                )
                .disabled(busy)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    // not destructive: that removes the row before the room has answered
                    Button(String(localized: "Muc2.defaults.remove", defaultValue: "Remove")) {
                        saveRules(list.enumerated().filter { $0.offset != index }.map(\.element))
                    }
                    .tint(SharedStyle.Colors.Status.red)
                }
            }
        }
        KitSection(title: String(localized: "Muc2.defaults.new", defaultValue: "New rule")) {
            KitPickerRow(
                title: String(localized: "Muc2.defaults.who", defaultValue: "Who"),
                value: Muc2Hat.title(newHat, own: ownHats),
                selection: $newHat,
                leading: { EmptyView() },
                options: {
                    ForEach(Muc2DefaultRules.builtIn + ownHats.map(\.uri), id: \.self) { Text(Muc2Hat.title($0, own: ownHats)).tag($0) }
                }
            )
            KitPickerRow(
                title: String(localized: "Muc2.defaults.where", defaultValue: "Channels"),
                value: newCategory.isEmpty ? String(localized: "Muc2.defaults.allChannels", defaultValue: "All channels") : newCategory,
                selection: $newCategory,
                leading: { EmptyView() },
                options: {
                    Text(String(localized: "Muc2.defaults.allChannels", defaultValue: "All channels")).tag("")
                    ForEach(categories, id: \.self) { Text($0).tag($0) }
                }
            )
            KitPickerRow(
                title: String(localized: "Muc2.defaults.level", defaultValue: "Level"),
                value: Muc2Level.title(newLevel),
                selection: $newLevel,
                leading: { EmptyView() },
                options: { levels }
            )
            KitActionRow(title: String(localized: "Muc2.defaults.add", defaultValue: "Add"), systemImage: "plus") {
                saveRules(Muc2DefaultRules.with(list, TackyTypes.MuxDefaultRule(
                    category: newCategory.isEmpty ? nil : newCategory, hat: newHat, level: newLevel
                )))
            }
            .disabled(busy || rules == nil)
        }
    }

    private var levels: some View {
        ForEach(Muc2Level.all, id: \.self) { Text(Muc2Level.title($0)).tag($0) }
    }

    private func ruleLabel(_ rule: TackyTypes.MuxDefaultRule) -> String {
        let channels = (rule.category ?? "").isEmpty
            ? String(localized: "Muc2.defaults.allChannels", defaultValue: "All channels")
            : rule.category ?? ""
        return "\(Muc2Hat.title(rule.hat, own: ownHats)) · \(channels)"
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
            self.error = ErrorText.message(error)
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
                self.error = ErrorText.message(error)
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
                self.error = ErrorText.message(error)
            }
            saving = false
        }
    }
}
