import Foundation
import XCTest
@testable import AnotherIM

/// `RoomCreator` over a runtime and the fake transport (GROUPCHATS-SPEC.md
/// §3.1): the whole creation, and every way it stops.
final class RoomCreatorTests: XCTestCase {
    private let account = "me@example.org"

    /// The owner form a fresh room hands out.
    private let ownerForm: JSONValue = [
        "type": "form",
        "fields": [
            ["var": "FORM_TYPE", "type": "hidden", "value": ["http://jabber.org/protocol/muc#roomconfig"]],
            ["var": "muc#roomconfig_roomname", "type": "text-single", "value": []],
            ["var": "muc#roomconfig_roomdesc", "type": "text-single", "value": []],
            ["var": "muc#roomconfig_membersonly", "type": "boolean", "value": ["0"]],
            ["var": "muc#roomconfig_whois", "type": "list-single", "value": ["moderators"]],
            ["var": "muc#roomconfig_persistentroom", "type": "boolean", "value": ["0"]],
            ["var": "muc#roomconfig_publicroom", "type": "boolean", "value": ["1"]]
        ]
    ]

    /// How the fake server behaves.
    struct Script: Sendable {
        /// The rooms that already exist: a join enters them with no 201.
        var existing: Set<String> = []
        /// Join refusals by room.
        var joinErrors: [String: String] = [:]
        var configError: String?
        var setConfigError: String?
        var form: JSONValue?
        var bookmarkError: String?
        var avatarError: String?
        var refusedMembers: Set<String> = []
        var mucsubSupported = false
        var discoItems: JSONValue = []
        var discoInfo: [String: JSONValue] = [:]
    }

    private func makeCreator(_ script: Script) async throws -> (RoomCreator, FakeTransport) {
        let (runtime, transport) = try await makeRuntime()
        let account = self.account
        let form = script.form ?? ownerForm
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            let room = frame.args["jid"].stringValue
            func reply(_ value: JSONValue) { if let token = frame.token { transport.answer(token, value) } }
            func refuse(_ text: String) { if let token = frame.token { transport.fail(token, text) } }
            switch (frame.module, frame.method) {
            case ("disco", "items"):
                reply(script.discoItems)

            case ("disco", "info"):
                reply(script.discoInfo[room] ?? ["features": [], "forms": [], "identities": []])

            case ("muc", "join"):
                if let error = script.joinErrors[room] { return refuse(error) }
                reply(["jid": .string(room), "nick": frame.args["nick"]])
                if !script.existing.contains(room) {
                    transport.emit("muc", "<RoomCreated>", ["acc": .string(account), "jid": .string(room)])
                }

            case ("muc", "get_config"):
                if let error = script.configError { return refuse(error) }
                reply(form)

            case ("muc", "set_config"):
                if let error = script.setConfigError { return refuse(error) }
                reply("")

            case ("bookmarks", "item"):
                if let error = script.bookmarkError { return refuse(error) }
                reply("")

            case ("muc", "set_avatar"):
                if let error = script.avatarError { return refuse(error) }
                reply("")

            case ("muc", "affiliation"):
                if script.refusedMembers.contains(frame.args["target"].stringValue) { return refuse("not-allowed") }
                reply("")

            case ("mucsub", "supported"):
                reply(.bool(script.mucsubSupported))

            default:
                reply("")
            }
        }
        let creator = RoomCreator(api: await runtime.api, events: { await runtime.events() }, createdTimeout: .milliseconds(300))
        return (creator, transport)
    }

    private func request(_ preset: RoomPreset = .privateGroup, localpart: String? = nil, service: String? = "conf.example.org", invitees: [String] = []) -> RoomCreationRequest {
        RoomCreationRequest(
            account: account, preset: preset, name: "  Team  ", description: "Ours",
            localpart: localpart, service: service, nick: "me", password: nil, avatar: nil, invitees: invitees
        )
    }

    // MARK: Success

    func testPrivateGroupHappyPath() async throws {
        let (creator, transport) = try await makeCreator(Script(mucsubSupported: true))
        let steps = StepRecorder()
        let outcome = try await creator.create(request(invitees: ["bob@x", "Bob@x", "carol@x", account])) { steps.add($0) }

        XCTAssertTrue(outcome.room.hasSuffix("@conf.example.org"))
        let localpart = String(outcome.room.split(separator: "@")[0])
        XCTAssertEqual(localpart.count, 12)
        XCTAssertTrue(outcome.failedInvites.isEmpty)
        XCTAssertTrue(outcome.warnings.isEmpty)
        XCTAssertEqual(outcome.skippedSettings.sorted(), ["mam", "muc#roomconfig_allowinvites", "muc#roomconfig_changesubject", "muc#roomconfig_enablearchiving", "muc#roomconfig_moderatedroom", "muc#roomconfig_passwordprotectedroom"])

        let methods = transport.sentMethods.filter { !$0.hasPrefix("conn ") }
        XCTAssertEqual(methods, [
            "muc is_joined", "muc join", "muc get_config", "muc set_config", "bookmarks item",
            "muc affiliation", "muc invite", "muc affiliation", "muc invite",
            "mucsub supported", "mucsub subscribe"
        ])
        let fields = transport.last("muc", "set_config")?.args["form"]["fields"].arrayValue ?? []
        func value(_ name: String) -> JSONValue? { fields.first { $0["var"].stringValue == name }?["value"] }
        XCTAssertEqual(transport.last("muc", "set_config")?.args["form"]["type"], "submit")
        XCTAssertEqual(value("muc#roomconfig_roomname"), ["Team"], "trimmed")
        XCTAssertEqual(value("muc#roomconfig_membersonly"), ["1"])
        XCTAssertEqual(value("muc#roomconfig_whois"), ["anyone"])
        XCTAssertEqual(value("muc#roomconfig_publicroom"), ["0"])
        XCTAssertEqual(value("FORM_TYPE"), ["http://jabber.org/protocol/muc#roomconfig"])
        XCTAssertEqual(transport.last("bookmarks", "item")?.args, [
            "acc": .string(account), "jid": .string(outcome.room), "autojoin": 1, "name": "Team", "nick": "me"
        ])
        XCTAssertEqual(transport.calls("muc", "invite").map { $0.args["to"] }, ["bob@x", "carol@x"])
        let recorded = await steps.all
        XCTAssertEqual(recorded, [.findingService, .creating, .configuring, .saving, .inviting(done: 0, total: 2), .inviting(done: 1, total: 2), .inviting(done: 2, total: 2)])
    }

    func testChannelWithItsOwnAddressAndAvatar() async throws {
        let (creator, transport) = try await makeCreator(Script())
        var req = request(.publicChannel, localpart: "News")
        req.avatar = Data([9])
        req.password = "pw"
        let outcome = try await creator.create(req)
        XCTAssertEqual(outcome.room, "news@conf.example.org")
        XCTAssertEqual(transport.last("muc", "join")?.args["password"], "pw")
        XCTAssertEqual(transport.last("muc", "set_avatar")?.args["data"], "CQ==")
        XCTAssertEqual(transport.last("bookmarks", "item")?.args["password"], "pw")
        let fields = transport.last("muc", "set_config")?.args["form"]["fields"].arrayValue ?? []
        XCTAssertEqual(fields.first { $0["var"] == "muc#roomconfig_membersonly" }?["value"], ["0"])
        XCTAssertNil(transport.last("mucsub", "subscribe"))
    }

    func testChannelInvitesWithoutMakingMembers() async throws {
        let (creator, transport) = try await makeCreator(Script())
        _ = try await creator.create(request(.publicChannel, localpart: "news", invitees: ["a@x"]))
        await settle()
        XCTAssertTrue(transport.calls("muc", "affiliation").isEmpty)
        XCTAssertEqual(transport.calls("muc", "invite").count, 1)
    }

    // MARK: Taken addresses

    func testAChannelAddressThatExistsIsTakenAndLeft() async throws {
        let (creator, transport) = try await makeCreator(Script(existing: ["news@conf.example.org"]))
        do {
            _ = try await creator.create(request(.publicChannel, localpart: "news"))
            XCTFail("taken")
        } catch {
            XCTAssertEqual(error as? RoomCreationError, .addressTaken("news@conf.example.org"))
        }
        await settle()
        XCTAssertEqual(transport.calls("muc", "join").count, 1, "a chosen address is tried once")
        XCTAssertEqual(transport.last("muc", "leave")?.args["jid"], "news@conf.example.org", "we walked into someone's room: out again")
        XCTAssertNil(transport.last("muc", "get_config"), "never configure someone else's room")
        XCTAssertNil(transport.last("bookmarks", "item"))
    }

    func testARoomWeAreInIsTakenWithoutJoiningIt() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in frame.method == "is_joined" ? true : "" }
        let creator = RoomCreator(api: await runtime.api, events: { await runtime.events() }, createdTimeout: .milliseconds(50))
        do {
            _ = try await creator.create(request(.publicChannel, localpart: "news"))
            XCTFail("taken")
        } catch {
            XCTAssertEqual(error as? RoomCreationError, .addressTaken("news@conf.example.org"))
        }
        await settle()
        XCTAssertNil(transport.last("muc", "join"), "joining again would reset it")
        XCTAssertNil(transport.last("muc", "leave"), "and the probe's leave would put us out")
    }

    func testTheProbeAsksForNoHistory() async throws {
        let (creator, transport) = try await makeCreator(Script(existing: ["news@conf.example.org"]))
        _ = try? await creator.create(request(.publicChannel, localpart: "news"))
        XCTAssertEqual(transport.last("muc", "join")?.args["history"], ["maxstanzas": 0])
    }

    func testARefusedJoinMeansTheAddressIsTaken() async throws {
        let (creator, transport) = try await makeCreator(Script(joinErrors: ["news@conf.example.org": "registration-required"]))
        do {
            _ = try await creator.create(request(.publicChannel, localpart: "news"))
            XCTFail("taken")
        } catch {
            XCTAssertEqual(error as? RoomCreationError, .addressTaken("news@conf.example.org"))
        }
        XCTAssertNil(transport.last("muc", "leave"), "never entered")
    }

    func testAPrivateGroupTriesFreshAddresses() async throws {
        // Every address the creator picks "exists" until the third.
        let (runtime, transport) = try await makeRuntime()
        let account = self.account
        let form = ownerForm
        let joins = Counter()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("muc", "join"):
                let room = frame.args["jid"]
                transport.answer(token, ["jid": room, "nick": "me"])
                if joins.increment() == 3 {
                    transport.emit("muc", "RoomCreated", ["acc": .string(account), "jid": room])
                }

            case ("muc", "get_config"):
                transport.answer(token, form)

            default:
                transport.answer(token, "")
            }
        }
        let creator = RoomCreator(api: await runtime.api, events: { await runtime.events() }, createdTimeout: .milliseconds(200))
        let outcome = try await creator.create(request())
        let rooms = transport.calls("muc", "join").map { $0.args["jid"].stringValue }
        XCTAssertEqual(rooms.count, 3)
        XCTAssertEqual(Set(rooms).count, 3, "a new address each time")
        XCTAssertEqual(outcome.room, rooms.last)
        XCTAssertEqual(transport.calls("muc", "leave").count, 2)
    }

    func testAPrivateGroupGivesUpAfterItsAttempts() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in frame.method == "join" ? ["jid": frame.args["jid"], "nick": "me"] : "" }
        var creator = RoomCreator(api: await runtime.api, events: { await runtime.events() }, createdTimeout: .milliseconds(50))
        creator.attempts = 2
        do {
            _ = try await creator.create(request())
            XCTFail("taken")
        } catch RoomCreationError.addressTaken {
        } catch {
            XCTFail("\(error)")
        }
        XCTAssertEqual(transport.calls("muc", "join").count, 2)
    }

    func testACreatedEventForAnotherRoomOrAccountDoesNotCount() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.method == "join" {
                transport.answer(token, ["jid": frame.args["jid"], "nick": "me"])
                transport.emit("muc", "RoomCreated", ["acc": "other@example.org", "jid": frame.args["jid"]])
                transport.emit("muc", "RoomCreated", ["acc": "me@example.org", "jid": "elsewhere@conf.example.org"])
            } else {
                transport.answer(token, "")
            }
        }
        let creator = RoomCreator(api: await runtime.api, events: { await runtime.events() }, createdTimeout: .milliseconds(100))
        do {
            _ = try await creator.create(request(.publicChannel, localpart: "x"))
            XCTFail("not ours")
        } catch {
            XCTAssertEqual(error as? RoomCreationError, .addressTaken("x@conf.example.org"))
        }
    }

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
            XCTAssertTrue(Bundle.main.preferredLocalizations.first != "en" || text.contains("members-only"), text)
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

/// Collects progress steps on the main actor, where the creator reports them.
@MainActor
final class StepRecorder {
    private(set) var all: [RoomCreationStep] = []

    func add(_ step: RoomCreationStep) {
        all.append(step)
    }
}

/// A thread-safe counter for the fake server's script.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}
