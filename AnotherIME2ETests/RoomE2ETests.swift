import Foundation
import XCTest
@testable import AnotherIM

/// A group chat of the two test accounts, made for the run and destroyed after it.
final class RoomE2ETests: E2ETestCase {
    func testAnInvitedPeerJoinsTheRoomAndAMessageReachesBoth() async throws {
        let session = try await session()
        let api = await session.api
        let (me, peer) = (session.first, session.second)
        let room = "e2e-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6).lowercased())@conference.another.im"
        let chat = RoomAddress.chat(room)
        let mark = await session.mark()

        _ = try await api.mucJoin(me, jid: room, nick: "e2e-owner")
        addTeardownBlock {
            try await api.mucDestroyRoom(me, jid: room, reason: "end of an E2E test")
        }
        _ = try await api.backend.request(TackyWire.Muc.createInstant(acc: me, jid: room))
        await api.mucInvite(me, jid: room, to: peer)
        _ = try await session.waitFor("\(peer) is invited to \(room)", since: mark) { event -> Bool? in
            guard event.account?.rawValue == peer else { return nil }
            if event.raw.matches("muc", "Invite"), RoomAddress.room(event.raw.jid) == room { return true }
            if case .messageNew(_, let message) = event.kind, message.content?.type == .invite, message.raw.serialized().lowercased().contains(room) {
                return true
            }
            return nil
        }
        _ = try await api.mucJoin(peer, jid: room, nick: "e2e-guest")
        addTeardownBlock {
            await api.mucLeave(peer, jid: room)
        }

        let body = uniqueBody("in the room")
        _ = try await api.messageSend(me, chat: chat, body: body)
        let got = try await session.waitFor("\(peer) gets “\(body)” in the room", since: mark) { event -> TackyMessage? in
            guard event.account?.rawValue == peer, case .messageNew(let jid, let message) = event.kind else { return nil }
            guard RoomAddress.room(jid) == room, message.body == body else { return nil }
            return message
        }
        XCTAssertFalse(got.isOutgoing)
        let echoed = try await session.ownRow(body, account: me, chat: chat)
        XCTAssertFalse(echoed.serverID.isEmpty, "the room's echo gives our row its stanza-id")
    }
}
