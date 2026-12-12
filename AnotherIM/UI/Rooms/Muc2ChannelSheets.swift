import SwiftUI

/// Who can see and write in a channel: one of four presets, the hat of the hat-gated one, and "Custom" for
/// what another client set, replaced only when a preset is picked (style guide 4в28).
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
        KitFormSheet(
            title: String(localized: "Muc2.access.who", defaultValue: "Who can see and write"),
            confirmTitle: String(localized: "Muc2.access.save", defaultValue: "Save"),
            canConfirm: canSave,
            isWorking: busy,
            error: error,
            onCancel: { dismiss() },
            onConfirm: save,
            content: {
                if have == nil, error == nil {
                    Section {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    KitSection(title: channelName) {
                        Picker(String(localized: "Muc2.access.who", defaultValue: "Who can see and write"), selection: Binding(
                            get: { picked?.rawValue ?? "custom" },
                            set: { value in
                                picked = Muc2AccessPreset(rawValue: value)
                                if picked == .hats, hat.isEmpty { hat = hats.first?.uri ?? "" }
                            }
                        )) {
                            ForEach(Muc2AccessPreset.allCases) { preset in
                                Text(preset.title)
                                    .font(SharedStyle.Fonts.body)
                                    .tag(preset.rawValue)
                                    .selectionDisabled(preset == .hats && hats.isEmpty)
                            }
                            if was.preset == nil {
                                Text(String(localized: "Muc2.access.custom", defaultValue: "Custom"))
                                    .font(SharedStyle.Fonts.body)
                                    .tag("custom")
                                    .selectionDisabled()
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    if picked == .hats {
                        Section {
                            KitPickerRow(
                                title: String(localized: "Muc2.access.hat", defaultValue: "Hat"),
                                value: hats.first { $0.uri == hat }?.title ?? "",
                                selection: $hat,
                                leading: { EmptyView() },
                                options: {
                                    ForEach(hats, id: \.uri) { hat in
                                        Text(hat.title).tag(hat.uri)
                                    }
                                }
                            )
                        }
                    }
                }
            }
        )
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
            self.error = ErrorText.message(error)
        }
        // the room's own hats, not the built-in ones
        hats = ((try? await api.muc2Hats(owner.rawValue, room: room)) ?? []).filter { !Muc2Hat.isBuiltIn($0.uri) }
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
                self.error = ErrorText.message(error)
            }
            busy = false
        }
    }
}

/// What of a room's channel reaches us while we are away (anotherim-js views/mux-notify.ts, mux-0 §8.2): all
/// messages, mentions or nothing, a row with a tick each, applied at once; whether that is our own choice or the
/// room's default (and for which hat), and Reset to default where the room has default rules. The service's
/// delivery, not the app's mute.
struct Muc2ChannelNotifySheet: View {
    @Environment(\.dismiss) private var dismiss
    let api: TackyAPI?
    let owner: BareJID
    let room: String
    let channel: String
    /// the room keeps default rules (its disco#info's `…#default-subscriptions`)
    let roomHasDefaults: Bool

    @State private var row: TackyTypes.MuxSubscription?
    @State private var loaded = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        KitForm {
            KitSection(title: String(localized: "Muc2.notify.about", defaultValue: "Notify me about"), note: source) {
                ForEach(Muc2Level.all, id: \.self) { level in
                    let isOn = loaded && Muc2Level.shown(row?.level) == level
                    Button {
                        set(level)
                    } label: {
                        KitRow(title: Muc2Level.title(level), leading: { EmptyView() }, trailing: {
                            if isOn {
                                Image(systemName: "checkmark")
                                    .font(SharedStyle.Fonts.body.weight(.semibold))
                                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                                    .accessibilityHidden(true)
                            }
                        })
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .disabled(busy || !loaded)
            if loaded, row?.origin == "explicit", roomHasDefaults {
                Section {
                    KitActionRow(title: String(localized: "Muc2.notify.reset", defaultValue: "Reset to default")) { set("default") }
                        .disabled(busy)
                }
            }
            if let error, !error.isEmpty {
                Section { KitFormError(text: error) }
            }
        }
        .tint(SharedStyle.Colors.Elements.active)
        .kitSheetBar(String(localized: "Muc2.notify.title", defaultValue: "Channel notifications"), close: { dismiss() })
        .task { await load() }
    }

    private var source: String {
        guard loaded else { return String(localized: "Muc2.notify.loading", defaultValue: "Loading…") }
        guard let row, row.origin == "explicit" else {
            if let hat = row?.hat, !hat.isEmpty {
                return String(localized: "Muc2.notify.defaultFor", defaultValue: "Default for \(Muc2Hat.title(hat))")
            }
            return String(localized: "Muc2.notify.default", defaultValue: "Default")
        }
        return String(localized: "Muc2.notify.yours", defaultValue: "Your choice")
    }

    private func take(_ rows: [TackyTypes.MuxSubscription]) {
        row = rows.first { $0.channel.lowercased() == channel.lowercased() }
        loaded = true
    }

    private func load() async {
        guard let api else { return }
        do {
            take(try await api.muc2Subscriptions(owner.rawValue, room: room))
        } catch {
            loaded = true
            self.error = ErrorText.message(error)
        }
    }

    private func set(_ level: String) {
        guard let api else { return }
        busy = true
        error = nil
        Task {
            do {
                take(try await api.muc2SetSubscription(owner.rawValue, room: room, channel: channel, level: level))
            } catch {
                self.error = ErrorText.message(error)
            }
            busy = false
        }
    }
}
