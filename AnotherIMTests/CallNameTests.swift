import XCTest
@testable import AnotherIM

/// Who a call says it is with: the name the chats show, in the app and on the system's screen.
@MainActor
final class CallNameTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let ann = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let stranger = try! BareJID("eve@example.org") // swiftlint:disable:this force_try

    func testACallWearsTheNickOfAContactTheRosterLeavesUnnamed() async throws {
        let phone = try await phone(nicks: [ann.rawValue: " Ann Lee "])
        _ = await phone.calls.startCall(to: ann, account: account)
        XCTAssertEqual(phone.calls.call?.name, "Ann Lee")
        XCTAssertEqual(phone.calls.call?.address, ann.rawValue)
    }

    func testTheRostersNameComesBeforeTheNick() async throws {
        let phone = try await phone(rosterName: "Mum", nicks: [ann.rawValue: "Ann Lee"])
        _ = await phone.calls.startCall(to: ann, account: account)
        XCTAssertEqual(phone.calls.call?.name, "Mum")
        XCTAssertEqual(phone.transport.calls("author", "get").count, 0)
    }

    func testWithNoNameTheAddressStandsAlone() async throws {
        let phone = try await phone(nicks: [ann.rawValue: ann.rawValue])
        _ = await phone.calls.startCall(to: ann, account: account)
        XCTAssertEqual(phone.calls.call?.name, ann.rawValue)
        XCTAssertNil(phone.calls.call?.address)
    }

    func testAPushRingsUnderTheNickWithTheMessagesClosed() async throws {
        let (me, jid) = (account.rawValue, ann.rawValue)
        let phone = try await phone(nicks: [ann.rawValue: "Ann Lee"])
        phone.transport.emit("conn", "State", ["acc": .string(account.rawValue), "state": "connected"])
        await waitUntil { await MainActor.run { phone.calls.callers.name(jid, account: me) == "Ann Lee" } }
        XCTAssertEqual(CallerMirror.load(from: phone.calls.callersURL), phone.calls.callers, "kept for a launch by a push")

        phone.transport.onSend = { [weak transport = phone.transport] frame in
            guard let transport, let token = frame.token else { return }
            if ["roster", "author"].contains(frame.module) {
                transport.fail(token, "\(frame.module) get: the main tier is closed (storage `call`)")
            } else {
                transport.answer(token, "")
            }
        }
        let push = AppCallPush(sender: ann.rawValue, sessionID: "tk-1", media: [.audio], account: account.rawValue)
        let rang = await phone.calls.reportIncomingVoIPPush(push)
        XCTAssertTrue(rang)
        let callID = try XCTUnwrap(phone.callKit.ringing.first)
        XCTAssertEqual(phone.callKit.name(of: callID), "Ann Lee")
        phone.transport.emit("calls", "Incoming", ["acc": .string(account.rawValue), "sid": "tk-1", "from": .string(ann.rawValue), "video": false])
        await waitUntil { await MainActor.run { phone.calls.call?.id == "tk-1" } }
        XCTAssertEqual(phone.calls.call?.name, "Ann Lee")
        XCTAssertEqual(phone.callKit.name(of: callID), "Ann Lee")
    }

    func testAChangedNickIsReadAgain() async throws {
        let (me, jid) = (account.rawValue, ann.rawValue)
        let nicks = Nicks([jid: "Ann"])
        let phone = try await phone(nicks: nicks)
        phone.transport.emit("conn", "State", ["acc": .string(account.rawValue), "state": "connected"])
        await waitUntil { await MainActor.run { phone.calls.callers.nicks[me]?[jid] == "Ann" } }
        nicks.value = [ann.rawValue: "Anna"]
        phone.transport.emit("nick", "Changed", ["acc": .string(account.rawValue), "jid": .string(ann.rawValue)])
        await waitUntil { await MainActor.run { phone.calls.callers.nicks[me]?[jid] == "Anna" } }
    }

    /// "Mum" from a stranger must not pass for the roster's on the lock screen
    func testAStrangersNickComesWithTheAddressOnTheSystemsScreen() {
        var call = CallSnapshot(id: "tk-1", callKitID: UUID(), account: account, peer: stranger, name: "Mum", direction: .incoming, phase: .ringingIn)
        XCTAssertEqual(call.systemName, "Mum")
        call.isStranger = true
        XCTAssertEqual(call.systemName, "Mum (eve@example.org)")
        call.name = stranger.rawValue
        XCTAssertEqual(call.systemName, "eve@example.org")
    }

    func testTheNicksGoWithTheContactAndAnOldFileHasNone() throws {
        var mirror = CallerMirror()
        mirror.set(account: account.rawValue, rows: [roster("")])
        mirror.nicks[account.rawValue] = [ann.rawValue: "Ann Lee"]
        XCTAssertEqual(mirror.name(ann.rawValue, account: account.rawValue), "Ann Lee")
        mirror.set(account: account.rawValue, rows: [roster("Mum")])
        XCTAssertEqual(mirror.name(ann.rawValue, account: account.rawValue), "Mum")
        mirror.set(account: account.rawValue, rows: [])
        XCTAssertEqual(mirror.nicks[account.rawValue], [:])
        let old = Data(#"{"accounts":{"me@example.org":{"ann@example.org":""}}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(CallerMirror.self, from: old).nicks, [:])
    }

    // MARK: - Helpers

    private struct Phone {
        let calls: CallsModel
        let transport: FakeTransport
        let callKit: FakeCallKit
    }

    private final class Nicks: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String: String]

        init(_ names: [String: String]) { self.names = names }

        var value: [String: String] {
            get { lock.withLock { names } }
            set { lock.withLock { names = newValue } }
        }
    }

    private func phone(rosterName: String = "", nicks: [String: String]) async throws -> Phone {
        try await phone(rosterName: rosterName, nicks: Nicks(nicks))
    }

    private func phone(rosterName: String = "", nicks: Nicks) async throws -> Phone {
        let (runtime, transport) = try await makeRuntime()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent("callers.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let row: JSONValue = ["jid": .string(ann.rawValue), "name": .string(rosterName), "subscription": "both"]
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch "\(frame.module) \(frame.method)" {
            case "roster get": transport.answer(token, [row])
            case "author get": transport.answer(token, .object(nicks.value.mapValues { .string($0) }))
            case "calls start": transport.answer(token, "tk-out")
            default: transport.answer(token, "")
            }
        }
        let callKit = FakeCallKit()
        let calls = CallsModel(runtime: runtime, logger: AppLogger(), callKit: callKit, callersURL: url)
        calls.microphonePermission = { true }
        await calls.start()
        addTeardownBlock { await calls.stop() }
        return Phone(calls: calls, transport: transport, callKit: callKit)
    }

    private func roster(_ name: String) -> RosterItem {
        RosterItem(["jid": .string(ann.rawValue), "name": .string(name)])
    }
}
