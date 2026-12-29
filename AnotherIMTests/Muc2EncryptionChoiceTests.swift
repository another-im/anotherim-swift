@testable import AnotherIM
import XCTest

final class Muc2EncryptionChoiceTests: XCTestCase {
    private let account = "me@example.org"
    private let room = "team@mux.example"

    func testARoomsEncryptionIsAskedOnlyWhereTheServiceCanEncryptIt() {
        let able = TackyTypes.MuxPolicy(encryptedLobby: true)
        for template in ["private-group", "team"] {
            for model in ["invite", "knock"] {
                XCTAssertTrue(Muc2Rules.isLobbyEncryptable(able, template: template, joinModel: model, isPublic: false))
                XCTAssertFalse(Muc2Rules.isLobbyEncryptable(able, template: template, joinModel: model, isPublic: true))
            }
            XCTAssertFalse(Muc2Rules.isLobbyEncryptable(able, template: template, joinModel: "open", isPublic: false))
        }
        XCTAssertFalse(Muc2Rules.isLobbyEncryptable(able, template: "community", joinModel: "invite", isPublic: false))
        XCTAssertFalse(Muc2Rules.isLobbyEncryptable(TackyTypes.MuxPolicy(), template: "team", joinModel: "invite", isPublic: false))
        XCTAssertFalse(Muc2Rules.isLobbyEncryptable(nil, template: "team", joinModel: "invite", isPublic: false))
    }

    func testAMismatchNamesWhatWasMadeAndAnyOtherRefusalDoesNot() {
        let made = Muc2Rules.madeOtherwise(TackyError.backend("mode_mismatch\nTeam@mux.example\nnone"))
        XCTAssertEqual(made?.jid, room)
        XCTAssertEqual(made?.encryption, "none")
        XCTAssertEqual(Muc2Rules.madeOtherwise(TackyError.backend("mode_mismatch\n\nunknown"))?.jid, "")
        XCTAssertNil(Muc2Rules.madeOtherwise(TackyError.backend("This service makes no encrypted rooms")))
    }

    @MainActor
    func testAMadeRoomIsJoinedAndSaidToBeOtherThanAsked() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            if "\(frame.module) \(frame.method)" == "mux create" {
                transport?.fail(token, "mode_mismatch\nteam@mux.example\nnone")
            } else {
                transport?.answer(token, [])
            }
        }
        let owner = try BareJID(account)
        let store = Muc2Store(runtime: runtime)
        do {
            _ = try await store.create(
                owner, service: "mux.example", name: "Team", description: "", isPublic: false,
                joinModel: "invite", template: "team", encryption: "omemo"
            )
            XCTFail("the room is not what was asked for")
        } catch {
            XCTAssertEqual(error as? Muc2MadeOtherwise, .room(room, encryption: "none"))
            XCTAssertEqual(ErrorText.message(error), "The room was made, but it is not encrypted")
        }
        XCTAssertEqual(transport.last("mux", "create")?.args["encryption"], "omemo")
        XCTAssertTrue(store.isMember(owner, room))
        XCTAssertEqual(transport.last("bookmarks", "item")?.args["jid"], .string(room))
    }

    @MainActor
    func testAChannelIsAskedForWithoutEncryptionOnlyWhenTurnedOff() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "mux create_channel": ["room": "team@mux.example", "channels": [["jid": "team.dev@mux.example", "kind": "text"]]]
            case "disco info": ["identities": [], "features": [.string(Muc2Rules.clearFeature)]]
            default: []
            }
        }
        let owner = try BareJID(account)
        let store = Muc2Store(runtime: runtime)
        let offered = await store.makesClearChannels(owner, room: room)
        XCTAssertTrue(offered)
        XCTAssertEqual(transport.last("disco", "info")?.args["jid"], "mux.example")
        _ = try await store.createChannel(owner, room: room, name: "Dev", kind: "text")
        XCTAssertEqual(transport.last("mux", "create_channel")?.args["encryption"], .null)
        _ = try await store.createChannel(owner, room: room, name: "Dev", kind: "text", isClear: true)
        XCTAssertEqual(transport.last("mux", "create_channel")?.args["encryption"], "none")
    }

    @MainActor
    func testAChannelThatDidNotSayIsToldByTheRoomsList() async throws {
        let encrypted = try await clearChannelRefusal(said: "unknown", listed: "omemo")
        XCTAssertEqual(encrypted, "The channel was made, but it is encrypted")
        let told = try await clearChannelRefusal(said: "omemo", listed: "none")
        XCTAssertEqual(told, "The channel was made, but it is encrypted", "its own word first")
        let unknown = try await clearChannelRefusal(said: "unknown", listed: nil)
        XCTAssertEqual(unknown, "The channel was made, but the server didn’t say whether it is encrypted")
    }

    @MainActor
    private func clearChannelRefusal(said: String, listed: String?) async throws -> String? {
        let (runtime, transport) = try await makeRuntime()
        transport.onSend = { [weak transport] frame in
            guard let token = frame.token else { return }
            switch "\(frame.module) \(frame.method)" {
            case "mux create_channel":
                transport?.fail(token, "mode_mismatch\nteam.dev@mux.example\n\(said)")

            case "mux channels":
                let row = listed.map { JSONValue.object(["jid": "team.dev@mux.example", "kind": "text", "encryption": .string($0)]) }
                transport?.answer(token, .array(row.map { [$0] } ?? []))

            default:
                transport?.answer(token, [])
            }
        }
        do {
            _ = try await Muc2Store(runtime: runtime).createChannel(BareJID(account), room: room, name: "Dev", kind: "text", isClear: true)
            return nil
        } catch {
            return ErrorText.message(error)
        }
    }
}
