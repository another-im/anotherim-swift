import SwiftUI

/// A hat's name on the hat's colour, white; grey words on a pale ground while it has none (style guide 4в29).
struct RoomHatPill: View {
    let title: String
    let angle: Double?

    static func color(_ angle: Double) -> Color {
        let row = HatColor.hsluv(angle)
        return Color(red: row.red, green: row.green, blue: row.blue)
    }

    var body: some View {
        Text(title)
            .font(SharedStyle.Fonts.caption.weight(.semibold))
            .foregroundStyle(angle == nil ? SharedStyle.Colors.Text.sub : .white)
            .lineLimit(1)
            .padding(SharedStyle.Label.pill)
            .background(angle.map(Self.color) ?? SharedStyle.Colors.Elements.inactive.opacity(0.15), in: Capsule())
    }
}

/// A room's hats: each with who wears it; a hat made, renamed and recoloured, put on by address, taken off and
/// destroyed.
struct RoomHatsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject var model: RoomHatsModel

    @State private var editing: HatDraft?
    @State private var puttingOn: TackyTypes.Hat?
    @State private var address = ""
    @State private var destroying: TackyTypes.Hat?

    var body: some View {
        KitList {
            if let error = model.error, !error.isEmpty {
                Section { KitFormError(text: error) }
            }
            if let hats = model.hats {
                if hats.isEmpty {
                    Section {
                        Text(String(localized: "Rooms.hats.empty", defaultValue: "No hats yet"))
                            .font(SharedStyle.Fonts.body)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
                ForEach(hats, id: \.uri) { hat in
                    Section { rows(hat) }
                }
            } else if model.error == nil {
                Section {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .tint(SharedStyle.Colors.Elements.active)
        .kitSheetBar(String(localized: "Rooms.hats.title", defaultValue: "Hats"), close: { dismiss() }, trailing: {
            KitBarButton(systemImage: "plus", label: String(localized: "Rooms.hats.new", defaultValue: "New hat…")) {
                let draft = HatDraft(uri: "urn:uuid:\(UUID().uuidString.lowercased())", title: "", angle: nil, isNew: true)
                editing = draft
                Task { await model.loadAutoAngle(draft.uri) }
            }
        })
        .task { await model.load() }
        .sheet(item: $editing) { draft in
            RoomHatEditSheet(draft: draft, autoAngle: model.autoAngles[draft.uri]) { title, angle in
                await model.save(draft, title: title, angle: angle)
                return model.error
            }
        }
        .alert(
            putOnTitle,
            isPresented: Binding(get: { puttingOn != nil }, set: { if !$0 { puttingOn = nil } }),
            presenting: puttingOn
        ) { hat in
            TextField(String(localized: "Rooms.hats.address", defaultValue: "Address"), text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: "Rooms.hats.putOn", defaultValue: "Put on")) { putOn(hat) }
        }
        .alert(
            String(localized: "Rooms.hats.destroy", defaultValue: "Destroy hat"),
            isPresented: Binding(get: { destroying != nil }, set: { if !$0 { destroying = nil } }),
            presenting: destroying
        ) { hat in
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: "Rooms.hats.destroy.confirm", defaultValue: "Destroy"), role: .destructive) {
                Task { await model.destroy(hat) }
            }
        } message: { hat in
            Text(String(localized: "Rooms.hats.destroy.message", defaultValue: "Take \(hat.title) off everyone and destroy it?"))
        }
    }

    private var putOnTitle: String {
        let hatTitle = puttingOn?.title ?? ""
        return String(localized: "Rooms.hats.putOn.title", defaultValue: "Put on \(hatTitle)")
    }

    @ViewBuilder
    private func rows(_ hat: TackyTypes.Hat) -> some View {
        HStack(spacing: SharedStyle.Space.x8) {
            RoomHatPill(title: hat.title, angle: model.angle(of: hat))
                .frame(maxWidth: .infinity, alignment: .leading)
            KitMenuButton(entries: { menu(hat) }, label: {
                Image(systemName: "ellipsis.circle")
                    .font(SharedStyle.Fonts.glyph)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                    .frame(minWidth: SharedStyle.Size.hitTarget - SharedStyle.Space.x8, minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
                    .contentShape(Rectangle())
            })
            .accessibilityLabel(String(localized: "Rooms.hats.more", defaultValue: "More for \(hat.title)"))
        }
        ForEach(model.wearers(of: hat), id: \.jid) { wearer in
            let user = wearer.jid ?? ""
            HStack(spacing: SharedStyle.Space.x8) {
                Text(user)
                    .font(SharedStyle.Fonts.callout)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    Task { await model.wear(hat, user: user, on: false) }
                } label: {
                    Image(systemName: "minus.circle")
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .frame(minWidth: SharedStyle.Size.hitTarget - SharedStyle.Space.x8, minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Rooms.hats.takeOff.from", defaultValue: "Take \(hat.title) off \(user)"))
            }
        }
    }

    private func menu(_ hat: TackyTypes.Hat) -> [KitMenuEntry] {
        [
            .item(KitMenuItem(id: "edit", title: String(localized: "Rooms.hats.edit", defaultValue: "Edit hat…"), systemImage: "pencil") {
                editing = HatDraft(uri: hat.uri, title: hat.title, angle: HatColor.angle(hat.hue), isNew: false)
            }),
            .item(KitMenuItem(id: "putOn", title: String(localized: "Rooms.hats.putOn.menu", defaultValue: "Put on…"), systemImage: "person.badge.plus") {
                address = ""
                puttingOn = hat
            }),
            .item(KitMenuItem(id: "destroy", title: String(localized: "Rooms.hats.destroy.menu", defaultValue: "Destroy hat…"), systemImage: "trash", role: .destructive) {
                destroying = hat
            })
        ]
    }

    private func putOn(_ hat: TackyTypes.Hat) {
        let typed = JIDText.bare(address.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let user = try? BareJID(typed), user.localpart != nil else {
            model.error = String(localized: "Rooms.hats.badAddress", defaultValue: "That is not an address")
            return
        }
        Task { await model.wear(hat, user: user.rawValue, on: true) }
    }
}

/// A hat's name and colour: Auto (the colour of its address) or one of eight, with the hat as it will read.
struct RoomHatEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    let draft: HatDraft
    /// the colour Auto gives; nil until it is read
    let autoAngle: Double?
    /// nil once saved, else the refusal
    let save: (String, Double?) async -> String?

    @State private var name = ""
    @State private var picked: Double?
    @State private var isWorking = false
    @State private var error: String?

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        KitFormSheet(
            title: draft.isNew ? String(localized: "Rooms.hats.newTitle", defaultValue: "New hat") : String(localized: "Rooms.hats.editTitle", defaultValue: "Edit hat"),
            confirmTitle: draft.isNew ? String(localized: "Rooms.hats.create", defaultValue: "Create") : String(localized: "Rooms.hats.save", defaultValue: "Save"),
            canConfirm: !trimmed.isEmpty,
            isWorking: isWorking,
            error: error,
            onCancel: { dismiss() },
            onConfirm: submit,
            content: {
                KitSection(title: String(localized: "Rooms.hats.name", defaultValue: "Name")) {
                    TextField(String(localized: "Rooms.hats.name", defaultValue: "Name"), text: $name)
                        .font(SharedStyle.Fonts.body)
                }
                KitSection(title: String(localized: "Rooms.hats.colour", defaultValue: "Colour")) {
                    HStack(spacing: 0) {
                        swatch(nil)
                        ForEach(HatColor.hues, id: \.self) { swatch($0) }
                    }
                    RoomHatPill(title: trimmed.isEmpty ? String(localized: "Rooms.hats.hat", defaultValue: "Hat") : trimmed, angle: picked ?? autoAngle)
                }
            }
        )
        .onAppear {
            name = draft.title
            picked = draft.angle
        }
    }

    private func swatch(_ angle: Double?) -> some View {
        let shown = angle ?? autoAngle
        let isChosen = picked == angle
        let side = SharedStyle.Fonts.element(28)
        let number = (HatColor.hues.firstIndex(of: angle ?? 0) ?? 0) + 1
        return Button {
            picked = angle
        } label: {
            ZStack {
                Circle().fill(shown.map(RoomHatPill.color) ?? SharedStyle.Colors.Elements.inactive.opacity(0.3))
                if angle == nil {
                    Circle().strokeBorder(SharedStyle.Colors.Text.sub, style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                }
                if isChosen {
                    Image(systemName: "checkmark")
                        .font(SharedStyle.Fonts.caption.bold())
                        .foregroundStyle(.white)
                } else if angle == nil {
                    Text(verbatim: "A")
                        .font(SharedStyle.Fonts.caption2.bold())
                        .foregroundStyle(.white)
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(angle == nil
            ? String(localized: "Rooms.hats.colour.auto", defaultValue: "Automatic colour")
            : String(localized: "Rooms.hats.colour.hue", defaultValue: "Colour \(number)"))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func submit() {
        isWorking = true
        Task {
            error = await save(trimmed, picked)
            isWorking = false
            if error == nil { dismiss() }
        }
    }
}
