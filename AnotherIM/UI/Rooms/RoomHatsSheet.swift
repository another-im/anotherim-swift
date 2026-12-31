import SwiftUI

/// A hat's name on the hat's colour, white (style guide 4в29).
struct HatPill: View {
    let title: String
    let angle: Double

    var body: some View {
        Text(title)
            .font(SharedStyle.Fonts.caption.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(SharedStyle.Label.pill)
            .background(HatColor.color(angle), in: Capsule())
    }
}

/// A hat over a message, in small type on a faint fill of its own hue; without an angle grey, the "+N" (style guide 4в29).
struct HatTag: View {
    let title: String
    let angle: Double?
    var ground = HatColor.Ground.bubble

    var body: some View {
        let words = HatColor.words(angle, on: ground)
        Text(title)
            .font(SharedStyle.Fonts.caption2.weight(.medium))
            .foregroundStyle(words)
            .lineLimit(1)
            .padding(SharedStyle.Label.tag)
            .background(words.opacity(HatColor.tagFill), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.x4, style: .continuous))
    }
}

/// A name with its wearer's hats after it: three at most, then "+N" for those beyond three (anotherim-js
/// views/hats.ts). Each is drawn whole or not at all, and only beside a whole name; one of the three with no room is
/// not counted, and "+N" gives way before a hat does (style guide 4в29).
struct HatsBesideName<Name: View>: View {
    static var inline: Int { 3 }

    let hats: [TackyTypes.Hat]
    /// the name in words, read together with the hats
    let spoken: String
    var ground = HatColor.Ground.bubble
    @ViewBuilder let name: Name

    var body: some View {
        if hats.isEmpty {
            name
        } else {
            HatSlack {
                ViewThatFits(in: .horizontal) {
                    ForEach((0...min(hats.count, Self.inline)).reversed(), id: \.self) { shown in
                        if !beyond.isEmpty { line(shown, counted: true) }
                        if shown > 0 { line(shown, counted: false) }
                    }
                    name
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "Rooms.hats.worn", defaultValue: "\(spoken), hats: \(titles(hats))"))
        }
    }

    private var beyond: ArraySlice<TackyTypes.Hat> { hats.dropFirst(Self.inline) }

    private func line(_ shown: Int, counted: Bool) -> some View {
        HStack(spacing: SharedStyle.Space.x4) {
            name
            Group {
                ForEach(0..<shown, id: \.self) { HatTag(title: hats[$0].title, angle: HatColor.angle(hats[$0]), ground: ground) }
                if counted {
                    HatTag(title: "+\(beyond.count)", angle: nil, ground: ground)
                        .help(titles(beyond))
                }
            }
            // hats come and go with the presence: the row stays the height it was measured at
            .frame(height: 0)
        }
        .fixedSize()
    }

    private func titles(_ hats: some Sequence<TackyTypes.Hat>) -> String {
        hats.map(\.title).joined(separator: ", ")
    }
}

/// The bubble measures its line, then draws it in just that width, where a rounding costs a hat: a point to spare.
private struct HatSlack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        let size = subviews.first?.sizeThatFits(spared(proposal)) ?? .zero
        return CGSize(width: min(size.width, proposal.width ?? size.width), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        subviews.first?.place(at: bounds.origin, proposal: spared(ProposedViewSize(bounds.size)))
    }

    private func spared(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width.map { $0 + 1 }, height: proposal.height)
    }
}

/// A room's hats for its owners and admins: each with its wearers, made, changed, put on by address, taken off and
/// destroyed through the room's urn:xmpp:hats:commands. A section a hat, its actions in the own menu on "…", a
/// wearer taken off by the red button in the row (style guide 4в29).
struct RoomHatsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let api: TackyAPI?
    let owner: BareJID
    /// the room's bare address
    let room: String

    @State private var hats: [TackyTypes.Hat]?
    @State private var worn: [TackyTypes.Hat] = []
    @State private var editing: HatDraft?
    @State private var puttingOn: TackyTypes.Hat?
    @State private var address = ""
    @State private var destroying: TackyTypes.Hat?
    @State private var error: String?

    var body: some View {
        KitList {
            if let error, !error.isEmpty {
                Section { KitFormError(text: error) }
            }
            if let hats {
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
            } else if error == nil {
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
                editing = HatDraft(uri: "urn:uuid:\(UUID().uuidString.lowercased())", title: "", angle: nil, isNew: true)
            }
        })
        .task { await load() }
        .sharedSheet(item: $editing) { draft in
            RoomHatEditSheet(draft: draft) { title, angle in
                try await api?.mucCreateHat(owner.rawValue, jid: room, title: title, uri: draft.uri, hue: angle)
                await load()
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
                run { try await api?.mucDestroyHat(owner.rawValue, jid: room, uri: hat.uri) }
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
            HatPill(title: hat.title, angle: HatColor.angle(hat))
                .frame(maxWidth: .infinity, alignment: .leading)
            KitMenuButton(entries: { menu(hat) }, label: {
                Image(systemName: "ellipsis.circle")
                    .font(SharedStyle.Fonts.glyph)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                    .frame(minWidth: SharedStyle.Size.hitTarget - SharedStyle.Space.x8, minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
                    .contentShape(Rectangle())
            })
            .accessibilityLabel(hat.title)
        }
        ForEach(worn.filter { $0.uri == hat.uri }, id: \.jid) { wearer in
            let user = wearer.jid ?? ""
            HStack(spacing: SharedStyle.Space.x8) {
                Text(user)
                    .font(SharedStyle.Fonts.callout)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    run { try await api?.mucWearHat(owner.rawValue, jid: room, uri: hat.uri, user: user, on: false) }
                } label: {
                    Image(systemName: "minus.circle")
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .frame(minWidth: SharedStyle.Size.hitTarget - SharedStyle.Space.x8, minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Rooms.hats.takeOff", defaultValue: "Take off"))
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
        let user = JIDText.bare(address.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let bare = try? BareJID(user) else {
            error = String(localized: "Rooms.hats.badAddress", defaultValue: "That is not an address")
            return
        }
        run { try await api?.mucWearHat(owner.rawValue, jid: room, uri: hat.uri, user: bare.rawValue, on: true) }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        error = nil
        Task {
            do {
                try await work()
            } catch {
                self.error = ErrorText.message(error)
            }
            await load()
        }
    }

    private func load() async {
        guard let api else { return }
        do {
            async let defined = api.mucHats(owner.rawValue, jid: room)
            async let assigned = api.mucAssignedHats(owner.rawValue, jid: room)
            let (list, wearers) = try await (defined, assigned)
            hats = list
            worn = wearers.filter { !($0.jid ?? "").isEmpty }
        } catch {
            if hats == nil { hats = [] }
            self.error = ErrorText.message(error)
        }
    }
}

/// A hat being made or changed.
struct HatDraft: Identifiable {
    let uri: String
    let title: String
    let angle: Double?
    let isNew: Bool
    var id: String { uri }
}

/// A hat's name and colour: Auto (the colour of its address) or one of eight circles, with the hat as it will read.
/// Save makes the hat or changes it under its URI.
struct RoomHatEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    let draft: HatDraft
    let save: (String, Double?) async throws -> Void

    @State private var name = ""
    @State private var picked: Double?
    @State private var saving = false
    @State private var error: String?

    /// Auto's angle
    private var auto: Double { HatColor.angle(uri: draft.uri) }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        KitFormSheet(
            title: draft.isNew ? String(localized: "Rooms.hats.newTitle", defaultValue: "New hat") : String(localized: "Rooms.hats.editTitle", defaultValue: "Edit hat"),
            confirmTitle: draft.isNew ? String(localized: "Rooms.hats.create", defaultValue: "Create") : String(localized: "Rooms.hats.save", defaultValue: "Save"),
            canConfirm: !trimmed.isEmpty,
            isWorking: saving,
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
                    HatPill(title: trimmed.isEmpty ? String(localized: "Rooms.hats.hat", defaultValue: "Hat") : trimmed, angle: picked ?? auto)
                }
            }
        )
        .onAppear {
            name = draft.title
            picked = draft.angle
        }
    }

    private func swatch(_ angle: Double?) -> some View {
        let chosen = picked == angle
        let side = SharedStyle.Fonts.element(28)
        return Button {
            picked = angle
        } label: {
            ZStack {
                Circle().fill(HatColor.color(angle ?? auto))
                if angle == nil {
                    Circle().strokeBorder(SharedStyle.Colors.Text.sub, style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                }
                if chosen {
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
            ? String(localized: "Rooms.hats.auto", defaultValue: "Auto")
            : String(localized: "Rooms.hats.colourN", defaultValue: "Colour \((HatColor.hues.firstIndex(of: angle ?? 0) ?? 0) + 1)"))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func submit() {
        guard !trimmed.isEmpty, !saving else { return }
        saving = true
        error = nil
        Task {
            do {
                try await save(trimmed, picked)
                dismiss()
            } catch {
                self.error = ErrorText.message(error)
            }
            saving = false
        }
    }
}
