import SwiftUI

/// Who can see and write in a channel: one of four presets, the hat of the hat-gated one, and "Custom" for
/// what another client set, replaced only when a preset is picked.
struct Muc2ChannelAccessSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject var model: Muc2ChannelAccessModel
    let channelName: String

    var body: some View {
        KitFormSheet(
            title: String(localized: "Muc2.access.who", defaultValue: "Who can see and write"),
            confirmTitle: String(localized: "Muc2.save", defaultValue: "Save"),
            canConfirm: model.canSave,
            isWorking: model.busy,
            error: model.error,
            onCancel: { dismiss() },
            onConfirm: {
                Task { if await model.save() { dismiss() } }
            },
            content: {
                if model.have == nil, model.error == nil {
                    Section {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    KitSection(title: channelName) {
                        Picker(String(localized: "Muc2.access.who", defaultValue: "Who can see and write"), selection: $model.picked) {
                            ForEach(Muc2AccessPreset.allCases) { preset in
                                Text(preset.title)
                                    .font(SharedStyle.Fonts.body)
                                    .tag(Muc2AccessPreset?.some(preset))
                                    .selectionDisabled(preset == .hats && model.hats.isEmpty)
                            }
                            if model.wasCustom {
                                Text(String(localized: "Muc2.access.custom", defaultValue: "Custom"))
                                    .font(SharedStyle.Fonts.body)
                                    .tag(Muc2AccessPreset?.none)
                                    .selectionDisabled()
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    if model.picked == .hats, !model.hats.isEmpty {
                        Section {
                            Picker(String(localized: "Muc2.access.hat", defaultValue: "Hat"), selection: $model.hat) {
                                ForEach(model.hats, id: \.uri) { hat in
                                    Text(hat.title.isEmpty ? Muc2Hat.title(hat.uri) : hat.title).tag(hat.uri)
                                }
                            }
                        }
                    }
                }
            }
        )
        .task { await model.load() }
    }
}

/// What of a channel reaches us while away: all messages, mentions or nothing; our own choice or the room's
/// default, taken back with Reset. Applied at once.
struct Muc2ChannelNotifySheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject var model: Muc2ChannelNotifyModel
    let channelName: String
    /// the room keeps default rules, so a choice of our own can go back to them
    var roomHasDefaults = true

    var body: some View {
        KitForm {
            KitSection(title: channelName, note: model.source) {
                ForEach(Muc2Level.all, id: \.self) { level in
                    Button {
                        Task { await model.set(level) }
                    } label: {
                        KitRow(title: Muc2Level.title(level), leading: { EmptyView() }, trailing: {
                            if model.loaded, model.level == level {
                                Image(systemName: "checkmark")
                                    .font(SharedStyle.Fonts.body.weight(.semibold))
                                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                                    .accessibilityHidden(true)
                            }
                        })
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.loaded && model.level == level ? .isSelected : [])
                }
            }
            .disabled(!model.loaded || model.busy)
            if model.isOwnChoice, roomHasDefaults {
                Section {
                    Button(String(localized: "Muc2.notify.reset", defaultValue: "Reset to default")) {
                        Task { await model.set("default") }
                    }
                    .font(SharedStyle.Fonts.body)
                    .disabled(model.busy)
                }
            }
            if let error = model.error, !error.isEmpty {
                Section { KitFormError(text: error) }
            }
        }
        .tint(SharedStyle.Colors.Elements.active)
        .kitSheetBar(String(localized: "Muc2.notify.title", defaultValue: "Notifications"), close: { dismiss() })
        .task { await model.load() }
    }
}
