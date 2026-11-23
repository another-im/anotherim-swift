import Foundation
import XCTest
@testable import AnotherIM

/// MLS channels over libtacky 1.3.0-beta7 (TACKY-MIGRATION.md §11,
/// MLS-API.md): `mls <ChannelStatus>` folded into the app's events, the
/// chat row's `muc2_mls` and `requires`, the frames the `channel_*` calls
/// and a channel with requirements send, the rules (gate, refusal words,
/// devices by person) and the store's handling of the event. Written blind,
/// 2026-11-23.
final class MlsChannelTests: XCTestCase {
    private let account = "me@example.org"
    private let channel = "proj.secret@muc2.example"

    private func kind(_ module: String, _ name: String, _ args: [String: JSONValue]) -> XMPPEventKind {
        var all = args
        all["acc"] = .string(account)
        return XMPPEvent(TackyEvent(module: module, name: name, args: .object(all))).kind
    }

    private func status(_ state: String, unvouched: Int = 0) -> TackyTypes.MlsChannelStatus {
        TackyTypes.MlsChannelStatus(fromWire: ["jid": .string(channel), "state": .string(state), "unvouched": .number(Double(unvouched))])
    }

    // MARK: - Events and rows

    func testChannelStatusIsTypedWithEveryField() {
        guard case .mlsChannel(let event) = kind("mls", "<ChannelStatus>", [
            "jid": "Proj.Secret@Muc2.example", "state": "compromised", "epoch": 4, "devices": 3, "people": 2,
            "unvouched": 1, "joined_epoch": 2, "joined_at": 1_700_000_000_000_000, "max_devices": 300,
            "history": "since-join", "history_from_members": true, "error": "",
        ]) else { return XCTFail("not an mls channel event") }
        XCTAssertEqual(event.channel, channel)
        XCTAssertEqual(event.status.state, "compromised")
        XCTAssertEqual(event.status.devices, 3)
        XCTAssertEqual(event.status.unvouched, 1)
        XCTAssertEqual(event.status.joinedAt, 1_700_000_000_000_000)
        XCTAssertEqual(event.status.historyFromMembers, true)
        XCTAssertEqual(MlsChannelRules.gate(event.status), .compromised)
    }

    func testMls0RoomStatusIsNotAChannelEvent() {
        if case .mlsChannel = kind("mls", "Status", ["jid": "den@conference.example", "on": true]) {
            XCTFail("mls/0's <Status> is a room's")
        }
    }

    func testTheChatRowSaysMls() {
        let row = ChatEntry(.object(["jid": .string(channel + "?join"), "groupchat": true, "muc2_room": "proj@muc2.example",
            "muc2_kind": "text", "muc2_mls": true, "requires": [.string(MlsChannelRules.namespace)]]))
        XCTAssertTrue(row.isMlsChannel)
        XCTAssertEqual(row.requires, [MlsChannelRules.namespace])
        let byRequirement = ChatEntry(.object(["jid": "x@muc2.example?join", "requires": [.string(MlsChannelRules.namespace)]]))
        XCTAssertTrue(byRequirement.isMlsChannel)
        XCTAssertFalse(ChatEntry(.object(["jid": "plain@muc2.example?join", "muc2_room": "proj@muc2.example"])).isMlsChannel)
    }

    // MARK: - Rules

    func testTheGateFollowsTheState() {
        XCTAssertEqual(MlsChannelRules.gate(nil), .waiting)
        XCTAssertEqual(MlsChannelRules.gate(status("off")), .plain)
        XCTAssertEqual(MlsChannelRules.gate(status("joining")), .waiting)
        XCTAssertEqual(MlsChannelRules.gate(status("verifying")), .waiting)
        XCTAssertEqual(MlsChannelRules.gate(status("ready")), .ready)
        XCTAssertEqual(MlsChannelRules.gate(status("left")), .out(reason: "left"))
        XCTAssertEqual(MlsChannelRules.gate(status("removed")), .out(reason: "removed"))
        XCTAssertEqual(MlsChannelRules.gate(status("failed")), .out(reason: "failed"))
        XCTAssertTrue(MlsChannelRules.maySend(status("ready")))
        XCTAssertTrue(MlsChannelRules.maySend(status("off")))
        XCTAssertFalse(MlsChannelRules.maySend(status("compromised", unvouched: 1)))
        XCTAssertFalse(MlsChannelRules.maySend(status("verifying")))
    }

    func testARefusalForMissingFeaturesIsRead() {
        XCTAssertEqual(MlsChannelRules.missingFeatures(inRefusal: "missing_features\nhttps://ns.another.im/mls/1"), [MlsChannelRules.namespace])
        XCTAssertEqual(MlsChannelRules.missingFeatures(inRefusal: "no_muc_face\n"), [])
        XCTAssertNil(MlsChannelRules.missingFeatures(inRefusal: "The room did not take us in"))
        XCTAssertTrue(MlsChannelRules.isMls(requires: ["urn:x", MlsChannelRules.namespace]))
        XCTAssertFalse(MlsChannelRules.isMls(requires: nil))
    }

    func testDevicesAreGroupedOursFirstAndNobodyLast() {
        func dev(_ jid: String, _ id: Int, vouched: Bool = true) -> TackyTypes.MlsChannelDevice {
            TackyTypes.MlsChannelDevice(fromWire: ["jid": .string(jid), "device": .number(Double(id)), "fingerprint": "ab",
                "trust": "trusted", "verified": false, "vouched": .bool(vouched), "leaf": .number(Double(id))])
        }
        let grouped = MlsChannelRules.grouped(
            [dev("", 0, vouched: false), dev("zoe@example.org", 3), dev(account, 2), dev("ann@example.org", 1), dev(account, 1)],
            me: account
        )
        XCTAssertEqual(grouped.map(\.jid), [account, "ann@example.org", "zoe@example.org", ""])
        XCTAssertEqual(grouped.first?.devices.map(\.device), [1, 2])
    }

    // MARK: - Frames

    func testTheChannelCallsSendTheSchemasFrames() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let (account, channel) = (self.account, self.channel)
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "mls channel_status": return ["jid": .string(channel), "state": "ready", "devices": 2]
            case "mls channel_members":
                return [["jid": .string(account), "device": 7, "fingerprint": "ff", "trust": "own", "verified": false,
                         "vouched": true, "leaf": 0]]
            case "mls channel_invite": return ["token": "TOK", "uri": "xmpp:proj@muc2.example?join;password=TOK"]
            case "mls voice_keys": return ["jid": "voice.proj@muc2.example", "state": "partial", "index": 0, "missing": ["occ-bob"]]
            case "muc2 create_channel": return ["room": "proj@muc2.example", "channels": [["jid": .string(channel), "kind": "text"]]]
            default: return ""
            }
        }
        try await api.mlsChannelJoin(account, channel: channel)
        XCTAssertEqual(transport.last("mls", "channel_join")?.args, ["acc": .string(account), "jid": .string(channel)])
        let st = try await api.mlsChannelStatus(account, channel: channel)
        XCTAssertEqual(st.state, "ready")
        XCTAssertEqual(st.devices, 2)
        let devices = try await api.mlsChannelMembers(account, channel: channel)
        XCTAssertEqual(devices.first?.leaf, 0)
        XCTAssertEqual(devices.first?.trust, "own")
        try await api.mlsChannelRemove(account, channel: channel, leaf: 3, reason: "unvouched")
        XCTAssertEqual(transport.last("mls", "channel_remove")?.args,
                       ["acc": .string(account), "jid": .string(channel), "leaf": 3, "reason": "unvouched"])
        try await api.mlsChannelSet(account, channel: channel, historyFromMembers: false)
        XCTAssertEqual(transport.last("mls", "channel_set")?.args["history_from_members"], 0, "a bool crosses as 0 or 1")
        try await api.mlsChannelEnable(account, channel: channel, on: true)
        XCTAssertEqual(transport.last("mls", "channel_enable")?.args["on"], 1)
        _ = try await api.mlsChannelInvite(account, channel: channel, to: "bob@example.org")
        XCTAssertEqual(transport.last("mls", "channel_invite")?.args["to"], "bob@example.org")
        let keys = try await api.mlsVoiceKeys(account, channel: "voice.proj@muc2.example")
        XCTAssertEqual(keys.state, "partial")
        XCTAssertEqual(keys.missing, ["occ-bob"])
        _ = try await api.muc2CreateChannel(account, room: "proj@muc2.example", slug: "secret", name: "secret", kind: "text",
                                           requires: [MlsChannelRules.namespace])
        XCTAssertEqual(transport.last("muc2", "create_channel")?.args["requires"], [.string(MlsChannelRules.namespace)])
    }

    // MARK: - The store

    @MainActor
    func testTheStoreKeepsTheEventsStatus() async throws {
        let store = MlsChannelStore(runtime: nil)
        let owner = try BareJID(account)
        guard case .mlsChannel(let event) = kind("mls", "ChannelStatus", ["jid": .string(channel), "state": "ready", "devices": 2])
        else { return XCTFail("not an mls channel event") }
        store.apply(event, owner: owner)
        XCTAssertEqual(store.status(owner, channel)?.devices, 2)
        XCTAssertEqual(store.gate(owner, channel), .ready)
    }
}
