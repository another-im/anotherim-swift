import Foundation

// MARK: - Derived

extension RoomViewModel {
    var title: String {
        if let name = entry?.name.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        if let name = state.info?.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        return room.localpart ?? room.rawValue
    }

    var subtitle: String {
        RoomPresentation.subtitle(state, now: now, isOnline: isOnline, ignored: ignored)
    }

    /// Every row of the member list, in its order.
    var memberRows: [RoomPresentation.MemberRow] {
        memberSections().flatMap(\.rows)
    }

    /// Everyone here and every member who is out, without the ignored: Members' count.
    var peopleCount: Int {
        memberSections().reduce(0) { $0 + ($1.section == .ignored ? 0 : $1.rows.count) }
    }

    var banner: RoomPresentation.Banner? {
        RoomPresentation.banner(state)
    }

    var abilities: RoomAbilities {
        state.abilities
    }

    /// Whether the composer's send goes through: wherever the gate leaves
    /// the composer up (`gate`), libtacky takes the message -- offline or
    /// on the way in, it waits for the join (anotherim-js
    /// state/chat-actions.ts `roomGate`).
    var canSend: Bool {
        gate == nil
    }

    var isMembersOnly: Bool {
        state.info?.membersOnly ?? true
    }
}

extension RoomViewModel {
    /// The real JIDs the room shows, ahead of the whole read (`reload`): the rows of those hidden by one wait for them.
    func readRealJIDs() async {
        var read: [TackyTypes.Occupant]?
        if state.occupants.isEmpty {
            read = try? await environment.api()?.mucOccupants(owner.rawValue, jid: roomJID)
        }
        // the room's own read may have landed first, its names not taken yet
        refreshRealJIDs(of: state.occupants.isEmpty ? read : nil)
    }
}
