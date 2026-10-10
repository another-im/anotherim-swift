import Foundation
import XCTest
@testable import AnotherIM

/// RoomCreator's failures and the MUC service it asks.
extension RoomCreatorTests {
    // MARK: Failures

    func testJoinFailuresThatAreNotATakenAddress() async throws {
        let (creator, _) = try await makeCreator(Script(joinErrors: ["news@conf.example.org": "remote-server-timeout"]))
        do {
            _ = try await creator.create(request(.publicChannel, localpart: "news"))
            XCTFail("failed")
        } catch {
            XCTAssertEqual(error as? RoomCreationError, .joinFailed(.timeout))
            XCTAssertEqual((error as? RoomCreationError)?.errorDescription, RoomJoinError.timeout.message)
        }
    }

    func testARefusedFormDestroysTheHalfMadeRoom() async throws {
        let (creator, transport) = try await makeCreator(Script(setConfigError: "not-acceptable"))
        do {
            _ = try await creator.create(request(.publicChannel, localpart: "news"))
            XCTFail("refused")
        } catch {
            XCTAssertEqual(error as? RoomCreationError, .configFailed("not-acceptable"))
        }
        await settle()
        XCTAssertEqual(transport.last("muc", "destroy_room")?.args["jid"], "news@conf.example.org")
        XCTAssertNil(transport.last("bookmarks", "item"), "nothing kept of it")
    }

    func testAnUnreadableFormDestroysTheRoomToo() async throws {
        let (creator, transport) = try await makeCreator(Script(configError: "forbidden"))
        do {
            _ = try await creator.create(request(.publicChannel, localpart: "news"))
            XCTFail("refused")
        } catch {
            XCTAssertEqual(error as? RoomCreationError, .configFailed("forbidden"))
        }
        await settle()
        XCTAssertNotNil(transport.last("muc", "destroy_room"))
    }

    func testAServerThatCannotMakeMembersOnlyGetsNoPrivateGroup() async throws {
        let form: JSONValue = ["type": "form", "fields": [["var": "muc#roomconfig_roomname", "type": "text-single", "value": []]]]
        let (creator, transport) = try await makeCreator(Script(form: form))
        do {
            _ = try await creator.create(request())
            XCTFail("refused")
        } catch RoomCreationError.configFailed(let text) {
            XCTAssertTrue(text.contains("members-only"), text)
        }
        await settle()
        XCTAssertNil(transport.last("muc", "set_config"), "an open room is never made in its place")
        XCTAssertNotNil(transport.last("muc", "destroy_room"))
    }

    func testLaterFailuresAreWarningsAndRefusedInvitesAreListed() async throws {
        let (creator, transport) = try await makeCreator(Script(bookmarkError: "item-not-found", avatarError: "too big", refusedMembers: ["bob@x"]))
        var req = request(invitees: ["bob@x", "carol@x"])
        req.avatar = Data([1])
        let outcome = try await creator.create(req)
        XCTAssertEqual(outcome.warnings, ["item-not-found", "too big"])
        XCTAssertEqual(outcome.failedInvites, ["bob@x": "not-allowed"])
        await settle()
        XCTAssertEqual(transport.calls("muc", "invite").map { $0.args["to"] }, ["carol@x"])
    }

    func testInputChecks() async throws {
        let (creator, transport) = try await makeCreator(Script())
        var blank = request()
        blank.name = "   "
        do {
            _ = try await creator.create(blank)
            XCTFail("empty name")
        } catch {
            XCTAssertEqual(error as? RoomCreationError, .emptyName)
        }
        do {
            _ = try await creator.create(request(.publicChannel, localpart: "bad name"))
            XCTFail("bad address")
        } catch {
            XCTAssertEqual(error as? RoomCreationError, .invalidAddress)
        }
        XCTAssertTrue(transport.sent.isEmpty, "checked before anything is sent")
        for error in [RoomCreationError.emptyName, .invalidAddress, .noService, .addressTaken("a@b"), .configFailed("x")] {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty)
        }
    }

    // MARK: The service

    func testFindServicePicksTheTextConference() async throws {
        let (creator, _) = try await makeCreator(Script(
            discoItems: [["jid": "upload.example.org", "name": "", "node": ""], ["jid": "Chat.example.org", "name": "", "node": ""]],
            discoInfo: [
                "upload.example.org": ["features": [], "forms": [], "identities": [["category": "store", "type": "file"]]],
                "Chat.example.org": ["features": [], "forms": [], "identities": [["category": "conference", "type": "text"]]]
            ]
        ))
        let service = try await creator.findService(account: account)
        XCTAssertEqual(service, "chat.example.org")
    }

    func testFindServiceFallsBackToConferenceDotDomain() async throws {
        let (creator, _) = try await makeCreator(Script(discoItems: [["jid": "irc.example.org", "name": "", "node": ""]], discoInfo: [
            "irc.example.org": ["features": [], "forms": [], "identities": [["category": "conference", "type": "irc"]]]
        ]))
        let service = try await creator.findService(account: account)
        XCTAssertEqual(service, "conference.example.org")
    }

    func testCreateFindsTheServiceWhenNoneIsGiven() async throws {
        let (creator, transport) = try await makeCreator(Script())
        let outcome = try await creator.create(request(.publicChannel, localpart: "n", service: "  "))
        XCTAssertEqual(outcome.room, "n@conference.example.org")
        XCTAssertEqual(transport.last("disco", "items")?.args["jid"], "example.org")
    }

    func testFindServiceNeedsAnAccount() async throws {
        let (creator, _) = try await makeCreator(Script())
        do {
            _ = try await creator.findService(account: "")
            XCTFail("no domain")
        } catch {
            XCTAssertEqual(error as? RoomCreationError, .noService)
        }
    }
}
