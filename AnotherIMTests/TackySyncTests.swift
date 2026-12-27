import Foundation
import XCTest
@testable import AnotherIM

/// The account's sync store as the app keeps it since libtacky 1.3
/// (TackySync.swift): a whole read never undoes a change heard while it was
/// out, an older read never lands over a newer one, and the folders merge
/// per workspace by their own stamps. And the C ABI the app is built for.
final class TackySyncTests: XCTestCase {
    private let acc = "ann@example.org"

    func testTheHeaderIsTheABIThisAppSpeaks() {
        XCTAssertEqual(LibraryTransport.headerABIVersion, LibraryTransport.abiVersion)
        // OMEMO is built into the iOS archive.
        XCTAssertNotEqual(LibraryTransport.builtProtocols & 0x01, 0)
        // so are olm, otr, mtproto and livekit, which libtacky leaves out unless told
        for bit: UInt32 in [0x02, 0x04, 0x08, 0x80] {
            XCTAssertNotEqual(LibraryTransport.builtProtocols & bit, 0, "protocol bit \(bit)")
        }
    }

    func testAChangeHeardDuringAReadIsKept() {
        let cache = TackySyncCache()
        let read = cache.beginRead(acc)
        cache.take(acc, "draft/a@x", .init(value: #"{"text":"new"}"#, ts: 9))
        cache.take(acc, "draft/b@x", nil)
        let changed = cache.finishRead(acc, read: read.read, startedAt: read.seq, entries: [
            "draft/a@x": .init(value: #"{"text":"old"}"#, ts: 1),
            "draft/b@x": .init(value: #"{"text":"gone since"}"#, ts: 1),
            "pins/c@x": .init(value: "[]", ts: 1)
        ])
        XCTAssertEqual(cache.value(acc, "draft/a@x")?.value, #"{"text":"new"}"#)
        XCTAssertNil(cache.value(acc, "draft/b@x"), "deleted while the read was out")
        XCTAssertEqual(cache.value(acc, "pins/c@x")?.value, "[]")
        XCTAssertEqual(changed, ["pins/c@x"])
        XCTAssertTrue(cache.isLoaded(acc))
    }

    func testAnOlderReadDoesNotLandOverANewerOne() {
        let cache = TackySyncCache()
        let first = cache.beginRead(acc)
        let second = cache.beginRead(acc)
        XCTAssertNotNil(cache.finishRead(acc, read: second.read, startedAt: second.seq, entries: ["k": .init(value: "new", ts: 2)]))
        XCTAssertNil(cache.finishRead(acc, read: first.read, startedAt: first.seq, entries: ["k": .init(value: "old", ts: 1)]))
        XCTAssertEqual(cache.value(acc, "k")?.value, "new")
    }

    func testSecretChatsAreKnownByTheirAddress() {
        let cache = TackySyncCache()
        XCTAssertTrue(cache.isSecret(acc, chat: "reed+e2e-7@telegram.example"))
        // A full JID is a room's private chat as well as an OTR chat: the row tells.
        XCTAssertFalse(cache.isSecret(acc, chat: "room@muc.example.org/nick"))
        XCTAssertFalse(cache.isSecret(acc, chat: "reed@example.org"))
        cache.noteSecret(acc, chat: "x@y")
        XCTAssertTrue(cache.isSecret(acc, chat: "x@y"))
    }

    func testWorkspacesMergePerWorkspaceAcrossTheAccounts() throws {
        let older = #"{"workspaces":[{"id":"w1","name":"Old","ts":1,"filter":{}},{"id":"w2","name":"Two","ts":1,"filter":{"kind":"muc"}}],"removed":[]}"#
        let newer = #"{"workspaces":[{"id":"w1","name":"New","ts":5,"filter":{}}],"removed":[{"id":"w2","ts":3}]}"#
        let tags = TackyAPI.workspaceTags(try XCTUnwrap(TackyWorkspaces(older)).merged(with: XCTUnwrap(TackyWorkspaces(newer)), now: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(tags.map(\.id), ["w1"], "w2 removed after its last change")
        XCTAssertEqual(tags.first?.name, "New")
        XCTAssertFalse(tags.first?.builtin ?? true)
        // A built-in id is never taken from the store.
        let shadow = TackyAPI.workspaceTags(try XCTUnwrap(TackyWorkspaces(#"{"workspaces":[{"id":"all","name":"Mine","ts":1}]}"#)))
        XCTAssertTrue(shadow.isEmpty)
    }

    func testStoredPinsRoundTrip() {
        let value = TackyStoredPin.value([TackyStoredPin(id: "s1", at: 1_764_417_787, also: ["o1"])])
        XCTAssertEqual(TackyStoredPin.list(value), [TackyStoredPin(id: "s1", at: 1_764_417_787, also: ["o1"])])
        XCTAssertEqual(TackyStoredPin.list("not json"), [])
    }
}
