import Foundation
import XCTest
@testable import AnotherIM

/// A 1×1 PNG, as `avatar data` sends the bytes.
private let onePixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="

/// `AvatarService` over the backend's `avatar` events: bytes fetched once
/// per hash and shared by every contact that names it, the disk cache read
/// before the backend, a removed picture, bytes that fail or do not decode,
/// the marks forgotten with the backend or the account, one update at a
/// time per account, and the cache's names and the log's type sniffing.
@MainActor
final class AvatarServiceTests: XCTestCase {
    private let me = "me@example.org"
    private var hashes: [String] = []

    override func tearDown() async throws {
        for hash in hashes {
            if let url = AvatarService.cacheURL(hash: hash) { try? FileManager.default.removeItem(at: url) }
        }
        try await super.tearDown()
    }

    /// A hash no other run has cached.
    private func freshHash() -> String {
        let hash = "test-" + UUID().uuidString
        hashes.append(hash)
        return hash
    }

    private func makeService(_ reply: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue?) async throws -> (AvatarService, FakeTransport) {
        let (runtime, transport) = try await makeRuntime()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if frame.method == "data", frame.args["hash"].stringValue.hasPrefix("test-refused") {
                transport.fail(token, "item-not-found")
            } else if let data = reply(frame) {
                transport.answer(token, data)
            }
        }
        let service = AvatarService(runtime: runtime, logger: AppLogger())
        service.start()
        service.start()
        await settle()
        return (service, transport)
    }

    func testOneHashIsFetchedOnceAndSharedAndAnEmptyHashRemovesThePicture() async throws {
        let (service, transport) = try await makeService { _ in .string(onePixel) }
        let account = try BareJID(me)
        let alice = try BareJID("alice@example.org")
        let bob = try BareJID("bob@example.org")
        let hash = freshHash()

        transport.emit("avatar", "Update", acc: me, ["jid": "alice@example.org", "hash": .string(hash)])
        await waitUntil { @MainActor in service.image(for: alice, account: account) != nil }
        transport.emit("avatar", "Update", acc: me, ["jid": "bob@example.org", "hash": .string(hash)])
        await waitUntil { @MainActor in service.image(for: bob, account: account) != nil }
        XCTAssertEqual(transport.calls("avatar", "data").count, 1, "the bytes of a hash are fetched once")
        XCTAssertEqual(service.imageData(for: bob, account: account), Data(base64Encoded: onePixel), "and kept on disk")

        transport.emit("avatar", "Update", acc: me, ["jid": "alice@example.org", "hash": ""])
        await waitUntil { @MainActor in service.image(for: alice, account: account) == nil }
        XCTAssertNotNil(service.image(for: bob, account: account))
        transport.emit("avatar", "Update", ["jid": "alice@example.org", "hash": .string(hash)])
        transport.emit("avatar", "Update", acc: me, ["jid": "not an address", "hash": .string(hash)])
        await settle()
        XCTAssertNil(service.image(for: alice, account: account), "no account, or no address: nothing")
    }

    func testADiskCachedPictureIsReadWithoutAskingTheBackend() async throws {
        let hash = freshHash()
        AvatarService.writeCache(hash: hash, data: try XCTUnwrap(Data(base64Encoded: onePixel)))
        let (service, transport) = try await makeService { _ in .string(onePixel) }
        let alice = try BareJID("alice@example.org")
        let account = try BareJID(me)
        transport.emit("avatar", "Update", acc: me, ["jid": "alice@example.org", "hash": .string(hash)])
        await waitUntil { @MainActor in service.image(for: alice, account: account) != nil }
        XCTAssertTrue(transport.calls("avatar", "data").isEmpty)
    }

    func testBytesThatFailOrDoNotDecodeLeaveNoPicture() async throws {
        let (service, transport) = try await makeService { _ in .string(Data("not a picture".utf8).base64EncodedString()) }
        let alice = try BareJID("alice@example.org")
        let refused = "test-refused-" + UUID().uuidString
        transport.emit("avatar", "Update", acc: me, ["jid": "alice@example.org", "hash": .string(refused)])
        let undecodable = freshHash()
        transport.emit("avatar", "Update", acc: me, ["jid": "bob@example.org", "hash": .string(undecodable)])
        await waitUntil { transport.calls("avatar", "data").count == 2 }
        await settle()
        XCTAssertNil(service.image(for: alice, account: try BareJID(me)))
        XCTAssertNil(service.image(for: try BareJID("bob@example.org"), account: try BareJID(me)))
    }

    func testTheProgressLineAndTheMarksAreForgottenWithTheBackendOrTheAccount() async throws {
        let (service, transport) = try await makeService { _ in .null }
        let account = try BareJID(me)
        let alice = try BareJID("alice@example.org")

        transport.emit("avatar", "Progress", acc: me, ["message": "uploading"])
        await waitUntil { @MainActor in service.progressMessages[account] == "uploading" }
        transport.emit("avatar", "Progress", acc: me, ["message": ""])
        transport.emit("avatar", "Progress", ["message": "nobody's"])
        await waitUntil { @MainActor in service.progressMessages.isEmpty }

        await service.request(alice, account: account)
        transport.emit("backend", "Dead", ["error": "gone"])
        await settle()
        await service.request(alice, account: account)
        XCTAssertEqual(transport.calls("avatar", "visible").count, 1, "the mark is forgotten, and a dead backend takes no frame")

        transport.emit("avatar", "Progress", acc: me, ["message": "uploading"])
        await waitUntil { @MainActor in service.progressMessages[account] != nil }
        transport.emit("account", "Removed", acc: me)
        await waitUntil { @MainActor in service.progressMessages.isEmpty }
    }

    func testOneUpdateOfAnAccountsPictureAtATime() async throws {
        let (service, transport) = try await makeService { frame in frame.method == "publish" ? nil : .null }
        let account = try BareJID(me)
        let picture = try XCTUnwrap(Data(base64Encoded: onePixel))
        let publish = Task { try await service.publish(picture, account: account) }
        await waitUntil { transport.last("avatar", "publish") != nil }

        do {
            try await service.publish(picture, account: account)
            XCTFail("a second publish ran")
        } catch {
            XCTAssertEqual((error as? XMPPError)?.kind, .internalError)
        }
        do {
            try await service.clearAvatar(account: account)
            XCTFail("a clear ran beside the publish")
        } catch {
            XCTAssertEqual((error as? XMPPError)?.kind, .internalError)
        }
        transport.answer(try XCTUnwrap(transport.last("avatar", "publish")?.token), .null)
        try await publish.value
        try await service.clearAvatar(account: account)
        XCTAssertNotNil(transport.last("avatar", "disable"))
    }

    func testTheCacheTakesOnlyPlainNamesAndTheLogSniffsTheType() {
        XCTAssertNil(AvatarService.cacheURL(hash: ""))
        XCTAssertNil(AvatarService.cacheURL(hash: ".hidden"))
        XCTAssertNil(AvatarService.cacheURL(hash: "a/../b"))
        XCTAssertNil(AvatarService.cacheURL(hash: String(repeating: "a", count: 129)))
        XCTAssertNil(AvatarService.readCache(hash: "a/b"))
        AvatarService.writeCache(hash: "a/b", data: Data([1]))

        func sniff(_ bytes: [UInt8]) -> String { AvatarService.sniff(Data(bytes)) }
        XCTAssertEqual(sniff([0x89, 0x50, 0x4E, 0x47]), "image/png")
        XCTAssertEqual(sniff([0xFF, 0xD8, 0xFF, 0xE0]), "image/jpeg")
        XCTAssertEqual(sniff(Array("GIF89a".utf8)), "image/gif")
        XCTAssertEqual(sniff(Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WEBP".utf8)), "image/webp")
        XCTAssertEqual(sniff(Array("<svg".utf8)), "image/svg+xml")
        XCTAssertEqual(sniff(Array("<?xml".utf8)), "image/svg+xml")
        XCTAssertEqual(sniff([0, 0, 0, 0x18] + Array("ftypheic".utf8)), "image/heif")
        XCTAssertEqual(sniff(Array("hello".utf8)), "application/octet-stream")
    }
}
