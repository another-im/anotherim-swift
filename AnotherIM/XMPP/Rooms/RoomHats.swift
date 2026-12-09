import Foundation

/// A hat's colour: its XEP-0392 hue angle drawn in HSLuv, or, with none, the angle of its URI.
enum HatColor {
    /// The colours offered besides Auto.
    static let hues: [Double] = [12, 40, 75, 130, 185, 245, 280, 330]

    /// The angle as the wire may carry it, folded into 0..<360.
    static func angle(_ hue: Double?) -> Double? {
        guard let hue, hue.isFinite else { return nil }
        return (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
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

/// A hat being made or changed.
struct HatDraft: Identifiable {
    let uri: String
    let title: String
    let angle: Double?
    let isNew: Bool
    var id: String { uri }
}

/// A room's hats (XEP-0317, a plain room's; a room with channels has its own in `Muc2Store`): the
/// hats it defines and who wears which, made, recoloured, put on by address, taken off and destroyed
/// (anotherim-js views/room-hats.ts). A hat with no hue of its own is drawn at its URI's angle.
@MainActor
final class RoomHatsModel: ObservableObject {
    /// nil until the first read
    @Published private(set) var hats: [TackyTypes.Hat]?
    /// one entry per address and hat
    @Published private(set) var worn: [TackyTypes.Hat] = []
    /// the angle of a hat with no hue, by URI (`color for`)
    @Published private(set) var autoAngles: [String: Double] = [:]
    /// the last refusal, in the backend's words
    @Published var error: String?

    let owner: BareJID
    let room: String
    private let api: @MainActor () -> TackyAPI?

    init(owner: BareJID, room: String, api: @escaping @MainActor () -> TackyAPI?) {
        self.owner = owner
        self.room = room
        self.api = api
    }

    /// who wears `hat`
    func wearers(of hat: TackyTypes.Hat) -> [TackyTypes.Hat] {
        worn.filter { $0.uri == hat.uri }
    }

    /// the angle a hat is drawn at: its own hue, else its URI's
    func angle(of hat: TackyTypes.Hat) -> Double? {
        HatColor.angle(hat.hue) ?? autoAngles[hat.uri]
    }

    func load() async {
        guard let api = api() else { return }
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
            self.error = ErrorText.message(error)
        }
    }

    /// Make a hat, or change the title and colour of the one with that URI; nil `angle` is Auto.
    func save(_ draft: HatDraft, title: String, angle: Double?) async {
        await run { api, acc, room in try await api.mucCreateHat(acc, jid: room, title: title, uri: draft.uri, hue: angle) }
    }

    func destroy(_ hat: TackyTypes.Hat) async {
        await run { api, acc, room in try await api.mucDestroyHat(acc, jid: room, uri: hat.uri) }
    }

    /// Put the hat on an address, or take it off.
    func wear(_ hat: TackyTypes.Hat, user: String, on: Bool) async {
        await run { api, acc, room in try await api.mucWearHat(acc, jid: room, uri: hat.uri, user: user, on: on) }
    }

    private func run(_ work: (TackyAPI, String, String) async throws -> Void) async {
        guard let api = api() else { return }
        do {
            try await work(api, owner.rawValue, room)
            error = nil
        } catch {
            self.error = ErrorText.message(error)
        }
        await load()
    }
}

// MARK: - Hats (XEP-0317)

extension TackyAPI {
    /// The room's hats.
    func mucHats(_ acc: String, jid: String) async throws -> [TackyTypes.Hat] {
        try await backend.call(TackyWire.Muc.hats(acc: acc, jid: jid))
    }

    /// Who wears which: one entry per address and hat.
    func mucAssignedHats(_ acc: String, jid: String) async throws -> [TackyTypes.Hat] {
        try await backend.call(TackyWire.Muc.assignedHats(acc: acc, jid: jid))
    }

    /// Make a hat, or change the title and colour of the one with that URI.
    func mucCreateHat(_ acc: String, jid: String, title: String, uri: String, hue: Double?) async throws {
        _ = try await backend.call(TackyWire.Muc.createHat(acc: acc, jid: jid, title: title, uri: uri, hue: hue))
    }

    /// Take the hat off everyone and remove it.
    func mucDestroyHat(_ acc: String, jid: String, uri: String) async throws {
        _ = try await backend.call(TackyWire.Muc.destroyHat(acc: acc, jid: jid, uri: uri))
    }

    /// Put the hat on `user` (a bare address), or take it off.
    func mucWearHat(_ acc: String, jid: String, uri: String, user: String, on: Bool) async throws {
        _ = try await backend.call(on
            ? TackyWire.Muc.assignHat(acc: acc, jid: jid, uri: uri, user: user)
            : TackyWire.Muc.unassignHat(acc: acc, jid: jid, uri: uri, user: user))
    }
}
