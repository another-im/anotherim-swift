import SwiftUI

/// A room with channels' settings: its name, its words, who can join, listed or not, guests; and the rules of
/// what reaches a new member by default, each shown only where we may change it.
struct Muc2RoomSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject var model: Muc2RoomSettingsModel

    @State private var newHat = Muc2Hat.everyone
    @State private var newCategory = ""
    @State private var newLevel = "all"

    var body: some View {
        KitFormSheet(
            title: String(localized: "Muc2.settings.title", defaultValue: "Room settings"),
            confirmTitle: String(localized: "Muc2.save", defaultValue: "Save"),
            canConfirm: model.canSave,
            isWorking: model.saving,
            error: model.error,
            onCancel: { dismiss() },
            onConfirm: {
                Task { if await model.save() { dismiss() } }
            },
            content: {
                if model.editsRoom {
                    roomSections
                }
                if model.editsDefaults {
                    rulesSection
                    newRuleSection
                }
            }
        )
        .task { await model.loadRules() }
    }

    @ViewBuilder private var roomSections: some View {
        KitSection(title: String(localized: "Muc2.settings.name", defaultValue: "Name")) {
            TextField(String(localized: "Muc2.settings.name", defaultValue: "Name"), text: $model.name)
                .font(SharedStyle.Fonts.body)
        }
        KitSection(title: String(localized: "Muc2.settings.about", defaultValue: "Description")) {
            TextField(String(localized: "Muc2.settings.about", defaultValue: "Description"), text: $model.about, axis: .vertical)
                .font(SharedStyle.Fonts.body)
                .lineLimit(1 ... 6)
        }
        Section {
            Picker(String(localized: "Muc2.settings.whoJoins", defaultValue: "Who can join"), selection: $model.joinModel) {
                ForEach(Muc2DefaultRules.joinModels, id: \.self) { joinModel in
                    Text(Muc2DefaultRules.joinModel(joinModel)).tag(joinModel)
                }
            }
            KitToggleRow(
                title: String(localized: "Muc2.settings.listed", defaultValue: "Listed"),
                subtitle: String(localized: "Muc2.settings.listed.note", defaultValue: "Shown in the service's list of rooms"),
                isOn: $model.listed
            )
            if model.guestsAllowed {
                KitToggleRow(
                    title: String(localized: "Muc2.settings.guests", defaultValue: "Guests"),
                    subtitle: String(localized: "Muc2.settings.guests.note", defaultValue: "People without an account can come in by a link"),
                    isOn: $model.guests
                )
            }
        }
    }

    private var rulesSection: some View {
        KitSection(
            title: String(localized: "Muc2.defaults.title", defaultValue: "Default notifications"),
            note: String(localized: "Muc2.defaults.note", defaultValue: "What reaches a member who has chosen nothing. A member's own choice stays.")
        ) {
            if let rules = model.rules {
                if rules.rules.isEmpty {
                    Text(String(localized: "Muc2.defaults.none", defaultValue: "No rules"))
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                ForEach(Array(rules.rules.enumerated()), id: \.offset) { index, rule in
                    Picker(model.ruleLabel(rule), selection: Binding(
                        get: { Muc2Level.shown(rule.level) },
                        set: { level in Task { await model.setRule(TackyTypes.MuxDefaultRule(category: rule.category, hat: rule.hat, level: level)) } }
                    )) {
                        levels
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(String(localized: "Muc2.defaults.remove", defaultValue: "Remove")) {
                            Task { await model.removeRule(at: index) }
                        }
                        .tint(SharedStyle.Colors.Status.red)
                    }
                }
                .disabled(model.busy)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var newRuleSection: some View {
        KitSection(title: String(localized: "Muc2.defaults.new", defaultValue: "New rule")) {
            Picker(String(localized: "Muc2.defaults.who", defaultValue: "Who"), selection: $newHat) {
                ForEach(Muc2DefaultRules.builtIn + model.ownHats.map(\.uri), id: \.self) { uri in
                    Text(Muc2Hat.title(uri, own: model.ownHats)).tag(uri)
                }
            }
            Picker(String(localized: "Muc2.defaults.where", defaultValue: "Where"), selection: $newCategory) {
                Text(String(localized: "Muc2.defaults.allChannels", defaultValue: "All channels")).tag("")
                ForEach(model.categories, id: \.self) { category in
                    Text(category).tag(category)
                }
            }
            Picker(String(localized: "Muc2.defaults.level", defaultValue: "Gets"), selection: $newLevel) {
                levels
            }
            Button {
                Task { await model.setRule(TackyTypes.MuxDefaultRule(category: newCategory.isEmpty ? nil : newCategory, hat: newHat, level: newLevel)) }
            } label: {
                Label(String(localized: "Muc2.defaults.add", defaultValue: "Add rule"), systemImage: "plus")
                    .font(SharedStyle.Fonts.body)
            }
            .disabled(model.busy || model.rules == nil)
        }
    }

    private var levels: some View {
        ForEach(Muc2Level.all, id: \.self) { level in
            Text(Muc2Level.title(level)).tag(level)
        }
    }
}
