import SwiftUI

// MARK: - Colour

/// A hat's colour: its XEP-0392 hue angle drawn in HSLuv, or, with none, the angle of its URI.
enum HatColor {
    /// The colours offered besides Auto.
    static let hues: [Double] = [12, 40, 75, 130, 185, 245, 280, 330]

    /// The angle as the wire may carry it, folded into 0..<360.
    static func angle(_ hue: Double?) -> Double? {
        guard let hue, hue.isFinite else { return nil }
        return (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }

    static func color(_ angle: Double) -> Color {
        let rgb = hsluv(angle)
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// Three numbers: a matrix row, or a colour.
    struct Row {
        let red: Double, green: Double, blue: Double
    }

    /// XYZ to linear sRGB.
    private static let rows = [
        Row(red: 3.240969941904521, green: -1.537383177570093, blue: -0.498610760293),
        Row(red: -0.96924363628087, green: 1.87596750150772, blue: 0.041555057407175),
        Row(red: 0.055630079696993, green: -0.20397695888897, blue: 1.056971514242878)
    ]
    private static let kappa = 903.2962962
    private static let epsilon = 0.0088564516
    private static let refU = 0.19783000664283
    private static let refV = 0.46831999493879

    private static func maxChroma(lightness: Double, hue: Double) -> Double {
        let hrad = hue / 360 * 2 * .pi
        let cube = pow(lightness + 16, 3) / 1_560_896
        let sub = cube > epsilon ? cube : lightness / kappa
        var best = Double.greatestFiniteMagnitude
        for row in rows {
            for bound in [0.0, 1.0] {
                let top1 = (284_517 * row.red - 94839 * row.blue) * sub
                let top2 = (838_422 * row.blue + 769_860 * row.green + 731_718 * row.red) * lightness * sub - 769_860 * bound * lightness
                let bottom = (632_260 * row.blue - 126_452 * row.green) * sub + 126_452 * bound
                let denom = sin(hrad) - top1 / bottom * cos(hrad)
                guard denom != 0 else { continue }
                let length = top2 / bottom / denom
                if length >= 0, length < best { best = length }
            }
        }
        return best
    }

    /// HSLuv at saturation 100 and lightness 50, XEP-0392's own, as sRGB 0...1.
    static func hsluv(_ hue: Double, saturation: Double = 100, lightness: Double = 50) -> Row {
        let chroma = maxChroma(lightness: lightness, hue: hue) / 100 * saturation
        let hrad = hue / 360 * 2 * .pi
        let varU = cos(hrad) * chroma / (13 * lightness) + refU
        let varV = sin(hrad) * chroma / (13 * lightness) + refV
        let cieY = lightness <= 8 ? lightness / kappa : pow((lightness + 16) / 116, 3)
        let cieX = -(9 * cieY * varU) / ((varU - 4) * varV - varU * varV)
        let cieZ = (9 * cieY - 15 * varV * cieY - varV * cieX) / (3 * varV)
        let channel = { (row: Row) -> Double in
            let linear = row.red * cieX + row.green * cieY + row.blue * cieZ
            let gamma = linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
            return (min(1, max(0, gamma)) * 255).rounded() / 255
        }
        return Row(red: channel(rows[0]), green: channel(rows[1]), blue: channel(rows[2]))
    }
}

/// A hat's name on its colour.
struct HatPill: View {
    let title: String
    /// Its hue angle; nil while the colour is unknown.
    let angle: Double?

    var body: some View {
        Text(title)
            .font(SharedStyle.Fonts.caption)
            .fontWeight(.semibold)
            .foregroundStyle(angle == nil ? SharedStyle.Colors.Text.sub : .white)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(SharedStyle.Label.pill)
            .background(angle.map(HatColor.color) ?? SharedStyle.Colors.Elements.inactive.opacity(0.15), in: Capsule())
    }
}

// MARK: - The room's hats

/// A room's hats for its owners and admins: each with its wearers, made, changed, put on by address,
/// taken off and destroyed through the room's urn:xmpp:hats:commands.
struct RoomHatsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let api: TackyAPI?
    let owner: BareJID
    /// The room's bare JID.
    let room: String

    @State private var hats: [TackyTypes.Hat]?
    @State private var worn: [TackyTypes.Hat] = []
    /// Auto's angle for each hat with no hue of its own, by URI.
    @State private var autoAngles: [String: Double] = [:]
    @State private var editing: HatDraft?
    @State private var puttingOn: TackyTypes.Hat?
    @State private var address = ""
    @State private var destroying: TackyTypes.Hat?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Section {
                        Text(error)
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    }
                }
                if let hats {
                    if hats.isEmpty {
                        Section {
                            Text(String(localized: "Rooms.hats.empty", defaultValue: "No hats yet"))
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                    ForEach(hats, id: \.uri) { hat in
                        Section { section(hat) }
                    }
                } else if error == nil {
                    Section { ProgressView() }
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle(String(localized: "Rooms.hats.title", defaultValue: "Hats"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.globalOk) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(String(localized: "Rooms.hats.new", defaultValue: "New hat…"), systemImage: "plus") {
                        editing = HatDraft(uri: "urn:uuid:\(UUID().uuidString.lowercased())", title: "", angle: nil, isNew: true)
                    }
                }
            }
            .sheet(item: $editing) { draft in
                RoomHatEditSheet(api: api, draft: draft, autoAngle: autoAngles[draft.uri]) { title, angle in
                    try await api?.mucCreateHat(owner.rawValue, jid: room, title: title, uri: draft.uri, hue: angle)
                    await load()
                }
            }
            .alert(
                String(localized: "Rooms.hats.putOn.title", defaultValue: "Put on \(puttingOn?.title ?? "")"),
                isPresented: Binding(get: { puttingOn != nil }, set: { if !$0 { puttingOn = nil } })
            ) {
                TextField(String(localized: "Rooms.hats.address", defaultValue: "Address"), text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                Button(.globalCancel, role: .cancel) {}
                Button(String(localized: "Rooms.hats.putOn", defaultValue: "Put on")) {
                    if let hat = puttingOn { putOn(hat) }
                }
            }
            .confirmationDialog(
                String(localized: "Rooms.hats.destroy", defaultValue: "Destroy hat"),
                isPresented: Binding(get: { destroying != nil }, set: { if !$0 { destroying = nil } }),
                titleVisibility: .visible,
                presenting: destroying
            ) { hat in
                Button(String(localized: "Rooms.hats.destroy.confirm", defaultValue: "Destroy"), role: .destructive) {
                    run { try await api?.mucDestroyHat(owner.rawValue, jid: room, uri: hat.uri) }
                }
            } message: { hat in
                Text(String(localized: "Rooms.hats.destroy.message", defaultValue: "Take \(hat.title) off everyone and destroy it?"))
            }
        }
        .task { await load() }
    }

    @ViewBuilder private func section(_ hat: TackyTypes.Hat) -> some View {
        HStack {
            HatPill(title: hat.title, angle: HatColor.angle(hat.hue) ?? autoAngles[hat.uri])
            Spacer()
            Menu {
                Button(String(localized: "Rooms.hats.edit", defaultValue: "Edit hat…"), systemImage: "pencil") {
                    editing = HatDraft(uri: hat.uri, title: hat.title, angle: HatColor.angle(hat.hue), isNew: false)
                }
                Button(String(localized: "Rooms.hats.putOn.menu", defaultValue: "Put on…"), systemImage: "person.badge.plus") {
                    address = ""
                    puttingOn = hat
                }
                Button(String(localized: "Rooms.hats.destroy.menu", defaultValue: "Destroy hat…"), systemImage: "trash", role: .destructive) {
                    destroying = hat
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .accessibilityLabel(hat.title)
            }
        }
        ForEach(worn.filter { $0.uri == hat.uri }, id: \.jid) { wearer in
            Text(wearer.jid ?? "")
                .font(SharedStyle.Fonts.callout)
                .lineLimit(1)
                .truncationMode(.middle)
                .swipeActions {
                    // not destructive: that removes the row before the room has answered
                    Button(String(localized: "Rooms.hats.takeOff", defaultValue: "Take off")) {
                        run { try await api?.mucWearHat(owner.rawValue, jid: room, uri: hat.uri, user: wearer.jid ?? "", on: false) }
                    }
                    .tint(SharedStyle.Colors.Status.red)
                }
                .contextMenu {
                    Button(String(localized: "Rooms.hats.takeOff", defaultValue: "Take off"), systemImage: "xmark", role: .destructive) {
                        run { try await api?.mucWearHat(owner.rawValue, jid: room, uri: hat.uri, user: wearer.jid ?? "", on: false) }
                    }
                }
        }
    }

    private func putOn(_ hat: TackyTypes.Hat) {
        let user = address.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/").first.map(String.init) ?? ""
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
                self.error = XMPPError.from(error).message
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
            for hat in list where HatColor.angle(hat.hue) == nil && autoAngles[hat.uri] == nil {
                autoAngles[hat.uri] = try? await api.colorFor(hat.uri).angle
            }
        } catch {
            if hats == nil { hats = [] }
            self.error = XMPPError.from(error).message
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

// MARK: - A hat's name and colour

/// The name, Auto or one of the colours, and the pill as it will look. Save makes the hat or changes it under its URI.
struct RoomHatEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    let api: TackyAPI?
    let draft: HatDraft
    /// Auto's angle, when already known.
    let autoAngle: Double?
    let save: (String, Double?) async throws -> Void

    @State private var name = ""
    @State private var picked: Double?
    @State private var auto: Double?
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                SharedSection(String(localized: "Rooms.hats.name", defaultValue: "Name")) {
                    TextField(String(localized: "Rooms.hats.name", defaultValue: "Name"), text: $name)
                }
                SharedSection(String(localized: "Rooms.hats.colour", defaultValue: "Colour")) {
                    HStack(spacing: 0) {
                        swatch(nil)
                        ForEach(HatColor.hues, id: \.self) { swatch($0) }
                    }
                    HatPill(title: trimmed.isEmpty ? String(localized: "Rooms.hats.hat", defaultValue: "Hat") : trimmed, angle: picked ?? auto)
                }
                if let error {
                    Text(error)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                }
            }
            .navigationTitle(draft.isNew
                ? String(localized: "Rooms.hats.newTitle", defaultValue: "New hat")
                : String(localized: "Rooms.hats.editTitle", defaultValue: "Edit hat"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.globalCancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft.isNew
                        ? String(localized: "Rooms.hats.create", defaultValue: "Create")
                        : String(localized: "Rooms.hats.save", defaultValue: "Save")) { submit() }
                        .disabled(saving || trimmed.isEmpty)
                }
            }
        }
        .onAppear {
            name = draft.title
            picked = draft.angle
            auto = autoAngle
        }
        .task {
            if auto == nil, let api { auto = try? await api.colorFor(draft.uri).angle }
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func swatch(_ angle: Double?) -> some View {
        let shown = angle ?? auto
        let chosen = picked == angle
        return Button {
            picked = angle
        } label: {
            ZStack {
                Circle().fill(shown.map(HatColor.color) ?? SharedStyle.Colors.Elements.inactive.opacity(0.3))
                if angle == nil {
                    Circle().strokeBorder(SharedStyle.Colors.Text.sub, style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                }
                if chosen {
                    Image(systemName: "checkmark").font(SharedStyle.Fonts.caption.bold()).foregroundStyle(.white)
                } else if angle == nil {
                    Text(verbatim: "A").font(SharedStyle.Fonts.caption2.bold()).foregroundStyle(.white)
                }
            }
            .frame(width: 28, height: 28)
            .frame(maxWidth: .infinity)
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
                self.error = XMPPError.from(error).message
            }
            saving = false
        }
    }
}
