import Foundation
import XCTest
@testable import AnotherIM

/// The account's sessions (anotherim-js state/sessions.ts): a `clients list`
/// decoded and grouped into online now and signed in, this device found by
/// its resource or its user-agent id, the fallback to our presence, and the
/// frames the screen sends.
@MainActor
final class OwnSessionsTests: XCTestCase {
    private let me = ThisDevice(boundJID: "me@example.org/phone-1", userAgentID: "ua-1")

    private func clients(_ list: JSONValue) -> [TackyTypes.Client] {
        [TackyTypes.Client](fromWire: list)
    }

    func testClientsAreGroupedAndThisDeviceComesFirst() throws {
        let list = clients([
            [
                "id": "c-laptop", "type": "session", "connected": true, "auth": ["fast"],
                "software": "Gajim", "device": "Laptop", "last_seen": "2026-11-09T10:00:00Z",
                "sessions": [["resource": "gajim-1", "state": "online", "ip": "198.51.100.7", "since": "2026-11-09T08:00:00Z"]]
            ],
            [
                "id": "c-this", "type": "session", "connected": true, "auth": ["password"],
                "software": "another.im", "device": "iPhone",
                "sessions": [["resource": "phone-1", "state": "online", "since": "2026-11-10T07:00:00.500Z"]]
            ],
            [
                "id": "c-old", "type": "access", "connected": false, "auth": ["grant"],
                "software": "Conversations", "last_seen": "2026-10-01T00:00:00Z", "last_ip": "203.0.113.9"
            ],
            [
                "id": "c-sleep", "type": "session", "connected": true, "auth": ["fast"],
                "software": "Monal", "last_seen": "2026-11-08T00:00:00Z",
                "sessions": [["resource": "monal-1", "state": "hibernated"]], "push": ["push.example.org"]
            ]
        ])
        let built = OwnSessions.build(clients: list, resources: [], me: me)
        XCTAssertTrue(built.managed)
        XCTAssertEqual(built.online.map(\.clientID), ["c-this", "c-laptop"])
        XCTAssertEqual(built.signedIn.map(\.clientID), ["c-sleep", "c-old"])

        let here = try XCTUnwrap(built.online.first)
        XCTAssertTrue(here.here)
        XCTAssertFalse(here.canRevoke)
        XCTAssertEqual(here.platform, "iOS")
        XCTAssertEqual(here.form, "phone")
        XCTAssertNotNil(here.since)

        let laptop = built.online[1]
        XCTAssertEqual(laptop.name, "Gajim")
        XCTAssertEqual(laptop.device, "Laptop")
        XCTAssertEqual(laptop.ip, "198.51.100.7")
        XCTAssertTrue(laptop.canRevoke)

        let sleeping = built.signedIn[0]
        XCTAssertTrue(sleeping.hibernated)
        XCTAssertTrue(sleeping.push)
        XCTAssertEqual(SessionsScreen.status(sleeping, now: .now), "Waiting to reconnect")

        let old = built.signedIn[1]
        XCTAssertEqual(old.ip, "203.0.113.9")
        XCTAssertFalse(old.connected)
    }

    func testAClientListedByOurUserAgentIdIsThisDevice() {
        let list = clients([["id": "client/ua-1", "type": "session", "connected": true, "auth": ["fast"]]])
        let built = OwnSessions.build(clients: list, resources: [], me: me)
        XCTAssertEqual(built.online.first?.here, true)
        XCTAssertFalse(ThisDevice(resource: "", userAgentID: "ua-1").isThisClient("client/ua-10"))
    }

    func testWithoutTheXepTheDevicesOnlineNowAreListed() {
        let built = OwnSessions.build(
            clients: nil,
            resources: [
                OwnResource(resource: "desk", form: "pc", client: "Dino"),
                OwnResource(resource: "phone-1", client: "another.im")
            ],
            me: me
        )
        XCTAssertFalse(built.managed)
        XCTAssertEqual(built.online.map(\.resource), ["phone-1", "desk"])
        XCTAssertTrue(built.online[0].here)
        XCTAssertFalse(built.online[1].canRevoke)
        XCTAssertTrue(built.signedIn.isEmpty)
    }

    func testThePlatformIsGuessedFromTheUserAgentsWords() {
        XCTAssertEqual(OwnSessions.guessPlatform("Conversations Android").platform, "Android")
        XCTAssertEqual(OwnSessions.guessPlatform("Gajim Windows 11").form, "pc")
        XCTAssertEqual(OwnSessions.guessPlatform("another.im iPad").platform, "iPadOS")
        XCTAssertEqual(OwnSessions.guessPlatform("Firefox").form, "web")
        // "arch" is a word of its own, not a part of "search".
        XCTAssertEqual(OwnSessions.guessPlatform("research tool").form, "")
    }

    func testTheDetailsLineSaysWhatIsKnown() {
        let session = OwnSession(
            clientID: "c", name: "Gajim", device: "", form: "pc", platform: "", ip: "198.51.100.7",
            resource: "r", connected: false, hibernated: false, since: nil, firstSeen: nil, lastSeen: nil,
            push: true, idleSince: 0, here: false
        )
        XCTAssertEqual(SessionsScreen.details(session), "Computer · 198.51.100.7 · Push notifications")
        XCTAssertEqual(SessionsScreen.status(session, now: .now), "Not connected")
    }

    // MARK: - Frames

    func testTheScreenAsksTheXepAndRevokesByClientId() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "conn bound_jid": return "me@example.org/phone-1"
            case "account user_agent_id": return "ua-1"
            case "clients supported": return true
            case "clients list": return [["id": "c-other", "type": "session", "connected": false, "auth": ["fast"], "software": "Dino"]]
            case "presence resources": return [:]
            case "clients revoke": return ""
            default: return .null
            }
        }
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        let account = try BareJID("me@example.org")
        await waitUntil { await runtime.state(for: account) == .ready }

        let model = SessionsModel(runtime: runtime, account: account)
        await model.load()
        guard case .loaded(let list) = model.phase else {
            return XCTFail("not loaded: \(model.phase)")
        }
        XCTAssertEqual(list.signedIn.map(\.clientID), ["c-other"])
        XCTAssertEqual(transport.last("clients", "list")?.args, ["acc": "me@example.org"])

        await model.revoke(list.signedIn[0])
        XCTAssertEqual(transport.last("clients", "revoke")?.args, ["acc": "me@example.org", "id": "c-other"])
        XCTAssertNil(model.errorMessage)
    }

    func testOfflineNothingIsAsked() async throws {
        let (runtime, transport) = try await makeRuntime()
        let model = SessionsModel(runtime: runtime, account: try BareJID("me@example.org"))
        await model.load()
        XCTAssertEqual(model.phase, .offline)
        XCTAssertTrue(transport.calls("clients", "supported").isEmpty)
    }

    func testAServerWithoutTheXepIsNotAskedForTheList() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "clients supported": return false
            case "presence resources": return ["phone-1": ["show": "available", "priority": 0, "idle_since": 0, "client": ["name": "another.im"]]]
            case "conn bound_jid": return "me@example.org/phone-1"
            default: return .null
            }
        }
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        let account = try BareJID("me@example.org")
        await waitUntil { await runtime.state(for: account) == .ready }
        let model = SessionsModel(runtime: runtime, account: account)
        await model.load()
        XCTAssertTrue(transport.calls("clients", "list").isEmpty)
        guard case .loaded(let list) = model.phase else {
            return XCTFail("not loaded")
        }
        XCTAssertFalse(list.managed)
        XCTAssertEqual(list.online.first?.here, true)
    }

    func testAPageOpenedWhileConnectingLoadsOnceReady() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "clients supported": return false
            case "presence resources": return [:]
            case "conn bound_jid": return "me@example.org/phone-1"
            default: return .null
            }
        }
        let account = try BareJID("me@example.org")
        let model = SessionsModel(runtime: runtime, account: account)
        await model.load()
        XCTAssertEqual(model.phase, .offline)

        let watching = Task { await model.reloadWhenReady() }
        defer { watching.cancel() }
        await settle()
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        await waitUntil { @MainActor in
            if case .loaded = model.phase { true } else { false }
        }
    }
}
