import Combine
import Foundation

/// The real bare JIDs a room shows of who is in it now.
struct RoomRealJIDs: Equatable, Sendable {
    var byNick: [String: String] = [:]
    var byOccupantID: [String: String] = [:]

    /// Of who wrote a message: by the occupant id it came with, which whoever takes the nick next does not have; by
    /// the nick only for one that came without (anotherim-js state/hidden-senders.ts).
    func author(occupantID: String, nick: String) -> String {
        (occupantID.isEmpty ? byNick[nick] : byOccupantID[occupantID]) ?? ""
    }
}

/// What a history cell needs to draw a room author, kept apart from the
/// room's state so a presence storm redraws no row (GROUPCHATS-SPEC.md §0,
/// p. 2-3): the authors' display names, their XEP-0392 colours, the real
/// JIDs the room shows (for avatars), and our own nick (for the mention tint).
@MainActor
final class RoomAuthorsModel: ObservableObject {
    /// `author get`: `from_jid` → display name.
    @Published private(set) var names: [String: String] = [:]
    /// nick → `#rrggbb`.
    @Published private(set) var colors: [String: String] = [:]
    @Published private(set) var realJIDs = RoomRealJIDs()
    /// The XEP-0317 hats of who is in the room now, by occupant id, or by nick in a room without ids; only those
    /// wearing any.
    @Published private(set) var hats: [String: [TackyTypes.Hat]] = [:]
    /// We may retract others' messages (a moderator, in a room that supports it).
    @Published private(set) var canModerate = false
    let room: String

    init(room: String = "") {
        self.room = room
    }

    /// The model of a 1:1 chat: empty, and never publishes.
    static let none = RoomAuthorsModel()

    func name(for message: TackyMessage, fallback: String) -> String {
        if let name = names[message.fromJID], !name.isEmpty { return name }
        return fallback
    }

    /// By the id the message came with, as `RoomRealJIDs.author`: whoever takes the nick next does not lend their hats
    /// to its rows.
    func hats(for message: TackyMessage) -> [TackyTypes.Hat] {
        hats[message.occupantID.isEmpty ? message.nick : message.occupantID] ?? []
    }

    /// `#rrggbb` (or `rrggbb`) as red, green, blue in 0...1; `nil` for anything else.
    nonisolated static func rgb(hex: String) -> RGB? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else { return nil }
        return RGB(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// A colour's channels, each in 0...1.
    struct RGB: Equatable, Sendable {
        let red: Double
        let green: Double
        let blue: Double
    }

    func realJID(forNick nick: String) -> BareJID? {
        realJIDs.byNick[nick].flatMap { try? BareJID($0) }
    }

    /// A stable key for a nick's letter avatar when the room hides the JID.
    func letterKey(forNick nick: String) -> BareJID? {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in nick.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        let domain = (try? BareJID(room))?.domain ?? "room.invalid"
        return try? BareJID("n\(String(hash, radix: 16))@\(domain)")
    }

    func setNames(_ names: [String: String]) {
        let names = names.mapValues(\.withoutInvisibleControls)
        if self.names != names { self.names = names }
    }

    func setName(_ name: String, for from: String) {
        let name = name.withoutInvisibleControls
        if names[from] != name { names[from] = name }
    }

    func mergeColors(_ colors: [String: String]) {
        let merged = self.colors.merging(colors) { _, new in new }
        if merged != self.colors { self.colors = merged }
    }

    func setRealJIDs(_ jids: RoomRealJIDs) {
        if realJIDs != jids { realJIDs = jids }
    }

    func setHats(_ hats: [String: [TackyTypes.Hat]]) {
        let hats = hats.mapValues { worn in
            worn.compactMap { hat in
                var hat = hat
                hat.title = hat.title.withoutInvisibleControls
                return hat.title.isEmpty ? nil : hat
            }
        }
        if self.hats != hats { self.hats = hats }
    }

    func setCanModerate(_ allowed: Bool) {
        if canModerate != allowed { canModerate = allowed }
    }
}
