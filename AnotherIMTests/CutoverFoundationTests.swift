@testable import AnotherIM
import AnotherXMPPC
import Foundation
import XCTest

final class CutoverFoundationTests: XCTestCase {
    func testBareJIDNormalizesAndRejectsInvalidValues() throws {
        XCTAssertEqual(try BareJID(" User@Example.org ").rawValue, "User@Example.org")
        XCTAssertEqual(try BareJID("example.org").rawValue, "example.org")
        XCTAssertThrowsError(try BareJID("user@"))
        XCTAssertThrowsError(try BareJID("user@example.org/resource"))
    }

    func testAccountsStoreRoundTripUsesSingleDatabaseKey() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let store = try AccountsStore(
            databaseURL: rootURL.appendingPathComponent("accounts.sqlite3"),
            key: Data(repeating: 0x11, count: 32)
        )
        let account = AccountRecord(
            bareJID: try BareJID("romeo@example.org"),
            password: "pencil",
            enabled: true,
            storageID: "romeo-storage",
            xmppDatabaseKey: Data(repeating: 0x22, count: 32),
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1)
        )

        _ = try await store.saveAccount(account)
        let stored = try await store.accounts()

        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored[0].bareJID, account.bareJID)
        XCTAssertEqual(stored[0].storageID, account.storageID)
        XCTAssertEqual(stored[0].xmppDatabaseKey, account.xmppDatabaseKey)
    }

    func testRuntimeAllocatesIndependentClientIDs() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let runtime = try XMPPRuntime()
        try await runtime.start()

        let first = try AccountRecord.provisional(
            bareJID: BareJID("first@example.org"),
            password: "pencil"
        )
        let second = try AccountRecord.provisional(
            bareJID: BareJID("second@example.org"),
            password: "pencil"
        )
        let firstID = try await runtime.addAccount(first, applicationSupportURL: rootURL)
        let secondID = try await runtime.addAccount(second, applicationSupportURL: rootURL)

        XCTAssertNotEqual(firstID, secondID)
        XCTAssertEqual(
            await runtime.activeAccounts(),
            [first.bareJID, second.bareJID]
        )

        await runtime.removeClient(firstID)

        XCTAssertEqual(await runtime.activeAccounts(), [second.bareJID])
        XCTAssertEqual(await runtime.state(for: second.bareJID), .stopped)

        await runtime.close()
    }

    func testStorageGenerationResetDeletesPreviousLayout() throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let obsoleteURL = rootURL.appendingPathComponent("obsolete.sqlite3")
        try Data([0x01]).write(to: obsoleteURL)

        XCTAssertTrue(try AppSharedPaths.prepareCurrentStorage(applicationSupportURL: rootURL))
        XCTAssertFalse(FileManager.default.fileExists(atPath: obsoleteURL.path))

        let retainedURL = rootURL.appendingPathComponent("retained")
        try Data([0x02]).write(to: retainedURL)
        XCTAssertFalse(try AppSharedPaths.prepareCurrentStorage(applicationSupportURL: rootURL))
        XCTAssertTrue(FileManager.default.fileExists(atPath: retainedURL.path))
    }

    func testRegistrationCaptchaStateExcludesImmutableFields() {
        let challenge = RegistrationChallenge(
            kind: .form,
            title: nil,
            instructions: nil,
            outOfBandURL: nil,
            outOfBandDescription: nil,
            fields: [
                RegistrationField(
                    variable: "FORM_TYPE",
                    type: "hidden",
                    label: nil,
                    description: nil,
                    required: false,
                    hidden: true,
                    fixed: false,
                    values: ["urn:xmpp:register:0"],
                    media: []
                ),
                RegistrationField(
                    variable: "ocr",
                    type: "text-single",
                    label: nil,
                    description: nil,
                    required: true,
                    hidden: false,
                    fixed: false,
                    values: [],
                    media: []
                ),
            ]
        )

        let state = RegistrationCaptchaState(challenge: challenge)

        XCTAssertNil(state.values["FORM_TYPE"])
        XCTAssertEqual(state.values["ocr"], "")
        XCTAssertEqual(state.fieldName, "ocr")
    }

    func testRemovingClientCancelsPendingCompletion() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let runtime = try XMPPRuntime()
        try await runtime.start()
        let account = try AccountRecord.provisional(
            bareJID: BareJID("pending@example.org"),
            password: "pencil"
        )
        let clientID = try await runtime.addAccount(account, applicationSupportURL: rootURL)
        let operationID = try await runtime.connect(clientID)
        let waiter = Task {
            try await runtime.waitForCompletion(operationID, clientID: clientID)
        }

        await runtime.removeClient(clientID)

        do {
            _ = try await waiter.value
            XCTFail("Expected pending operation cancellation")
        } catch let error as XMPPError {
            XCTAssertEqual(error.code, Int32(AXC_ERROR_INTERRUPTED.rawValue))
        }

        await runtime.close()
    }

    func testAccountsStoreUpdatesEnabledState() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let store = try AccountsStore(
            databaseURL: rootURL.appendingPathComponent("accounts.sqlite3"),
            key: Data(repeating: 0x31, count: 32)
        )
        let account = try AccountRecord.provisional(
            bareJID: BareJID("state@example.org"),
            password: "pencil"
        )
        _ = try await store.saveAccount(account)

        let disabled = try await store.setAccountEnabled(false, for: account.bareJID)
        XCTAssertFalse(disabled.enabled)
        XCTAssertTrue(try await store.enabledAccounts().isEmpty)

        let enabled = try await store.setAccountEnabled(true, for: account.bareJID)
        XCTAssertTrue(enabled.enabled)
        XCTAssertEqual(try await store.enabledAccounts().map(\.bareJID), [account.bareJID])
    }

    func testSnapshotValuesOwnCopiedData() throws {
        var source = Data([0x01, 0x02, 0x03])
        let jid = try BareJID("avatar@example.org")
        let snapshot = AvatarSnapshot(
            jid: jid,
            hash: "hash",
            mimeType: "image/png",
            source: .pep,
            byteCount: source.count,
            width: 1,
            height: 1,
            data: source
        )

        source[0] = 0xFF

        XCTAssertEqual(snapshot.data, Data([0x01, 0x02, 0x03]))
    }

    func testRosterAndPresenceSnapshotsRemainAccountScoped() throws {
        let owner = try BareJID("owner@example.org")
        let contact = try BareJID("contact@example.org")
        let roster = RosterSnapshot(
            revision: 7,
            version: "v1",
            items: [
                RosterContactSnapshot(
                    jid: contact,
                    name: "Contact",
                    subscription: .both,
                    ask: .none,
                    approved: true,
                    groups: ["Friends"]
                ),
            ]
        )
        let event = XMPPEvent(
            clientID: XMPPClientID(rawValue: 42),
            account: owner,
            sequence: 9,
            kind: .rosterChanged(roster)
        )

        XCTAssertEqual(event.account, owner)
        XCTAssertEqual(event.kind, .rosterChanged(roster))
    }
}
