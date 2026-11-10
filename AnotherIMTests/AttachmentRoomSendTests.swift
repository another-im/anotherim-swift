import Foundation
import XCTest
@testable import AnotherIM

/// A file sent into a room goes to the room's chat (`room@service?join`), as
/// its text does. The backend tells a groupchat send from a 1:1 one by that
/// suffix alone, so a bare room JID made a private chat with the room and
/// sent the file there (BUG_86, fixed in bd4a3d5 by ChatViewModel handing
/// `chatJID` over and AttachmentService keeping the chat a String). These
/// pin the second half: the chat reaches `upload_slot` and `send_file` as
/// given, never cut down to a bare JID.
final class AttachmentRoomSendTests: XCTestCase {
    private static let room = "team@conference.example.org?join"

    private static let slot: JSONValue = [
        "put_url": "https://up.example.org/put/a.txt",
        "get_url": "https://up.example.org/get/a.txt",
        "headers": .array([]),
        "max_file_size": 0,
        "encrypt": false
    ]

    /// A service over a fake backend, and a small text file to send (no
    /// thumbnail is made for it).
    private struct Fixture {
        let service: AttachmentService
        let transport: FakeTransport
        let file: URL
    }

    /// The backend answers with `reply`.
    private func makeService(_ reply: @escaping @Sendable (FakeTransport.SentFrame) -> JSONValue?) async throws -> Fixture {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests(reply)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentRoomSendTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("a.txt")
        try Data("hello".utf8).write(to: file)
        let service = AttachmentService(
            runtime: runtime,
            logger: AppLogger(),
            store: try AttachmentStore(rootURL: root.appendingPathComponent("store")),
            automaticDownloadPolicy: AttachmentAutomaticDownloadPolicy(enabled: false, wifiMaximumByteCount: 0, cellularMaximumByteCount: 0)
        )
        return Fixture(service: service, transport: transport, file: file)
    }

    /// The slot and the PUT succeed.
    private func makeWorkingService() async throws -> Fixture {
        try await makeService { frame in
            switch "\(frame.module) \(frame.method)" {
            case "message upload_slot":
                return Self.slot

            case "http upload":
                return ["status": 201, "body": "", "url": "https://up.example.org/put/a.txt"]

            default:
                return nil
            }
        }
    }

    func testAnAutomaticFetchNamesWhoSharedTheFile() throws {
        let account = try BareJID("ann@example.org")
        let chat = try BareJID("bob@example.org")
        let ours = TackyMessage(["timestamp": 1, "is_outgoing": true, "from_jid": "ann@example.org"])
        let theirs = TackyMessage(["timestamp": 2, "is_outgoing": false, "from_jid": "bob@example.org"])
        let occupant = TackyMessage(["timestamp": 3, "is_outgoing": false, "from_jid": "room@muc.example.org/carol"])
        let unnamed = TackyMessage(["timestamp": 4, "is_outgoing": false])
        XCTAssertEqual(AttachmentService.sender(of: ours, account: account, chat: chat), "ann@example.org")
        XCTAssertEqual(AttachmentService.sender(of: theirs, account: account, chat: chat), "bob@example.org")
        XCTAssertEqual(AttachmentService.sender(of: occupant, account: account, chat: chat), "room@muc.example.org/carol")
        XCTAssertEqual(AttachmentService.sender(of: unnamed, account: account, chat: chat), "bob@example.org")
    }

    func testAFileInARoomAsksForTheSlotAndSendsToTheRoomsChat() async throws {
        let fixture = try await makeWorkingService()
        let account = try BareJID("ann@example.org")

        try await fixture.service.send(try PickedAttachment.file(fixture.file, temporary: false), account: account, chat: Self.room)

        let slot = try XCTUnwrap(fixture.transport.last("message", "upload_slot"))
        XCTAssertEqual(slot.args["chat"], .string(Self.room))
        let asked = slot.args["name"].stringValue
        XCTAssertNotEqual(asked, "a.txt", "the slot is asked under a name of its own")
        XCTAssertTrue(asked.hasSuffix(".txt"))
        let sent = try XCTUnwrap(fixture.transport.last("message", "send_file"))
        XCTAssertEqual(sent.args["name"], "a.txt", "the share says the real one")
        XCTAssertEqual(sent.args["acc"], "ann@example.org")
        XCTAssertEqual(sent.args["chat"], .string(Self.room))
        XCTAssertEqual(sent.args["url"], "https://up.example.org/get/a.txt")
    }

    func testAVoiceNoteInARoomGoesToTheRoomsChat() async throws {
        let fixture = try await makeWorkingService()
        let account = try BareJID("ann@example.org")

        try await fixture.service.sendVoiceNote(fileURL: fixture.file, durationMilliseconds: 1500, account: account, chat: Self.room)

        let sent = try XCTUnwrap(fixture.transport.last("message", "send_file"))
        XCTAssertEqual(sent.args["chat"], .string(Self.room))
        XCTAssertEqual(sent.args["kind"], "voice")
    }

    func testAVoiceNoteRecordedOfflineStaysAFailedUploadToRetry() async throws {
        let fixture = try await makeWorkingService()
        let account = try BareJID("ann@example.org")
        await fixture.service.suspendAccount(account)

        do {
            try await fixture.service.sendVoiceNote(fileURL: fixture.file, durationMilliseconds: 60_000, account: account, chat: Self.room)
            XCTFail("offline: nothing goes")
        } catch {}

        // Kept, with its reason, and the recording with it: it cannot be made again.
        let pending = await fixture.service.pendingUploads(account: account, chat: Self.room)
        let failed = try XCTUnwrap(pending.first)
        XCTAssertNotNil(failed.error)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.file.path))

        // Back online, the retry sends it as a voice note.
        await fixture.service.resumeAccount(account)
        try await fixture.service.retryUpload(id: failed.id, account: account)
        XCTAssertEqual(fixture.transport.last("message", "send_file")?.args["kind"], "voice")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.file.path), "sent: the temporary recording goes")
    }

    func testAnEmptyRecordingIsDeleted() async throws {
        let fixture = try await makeWorkingService()
        let empty = fixture.file.deletingLastPathComponent().appendingPathComponent("voice.m4a")
        FileManager.default.createFile(atPath: empty.path, contents: Data())

        do {
            try await fixture.service.sendVoiceNote(fileURL: empty, durationMilliseconds: 1000, account: try BareJID("ann@example.org"), chat: Self.room)
            XCTFail("an empty file is no note")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: empty.path))
    }

    func testAFileGoesWithItsHashAndItsCaptionAttached() async throws {
        let fixture = try await makeWorkingService()
        let account = try BareJID("ann@example.org")

        try await fixture.service.send(try PickedAttachment.file(fixture.file, caption: "look", temporary: false), account: account, chat: Self.room)

        let sent = try XCTUnwrap(fixture.transport.last("message", "send_file"))
        XCTAssertEqual(sent.args["hash"], "LPJNul+wow4m6DsqxbninhsWHlwfp0JecwQzYpOLmCQ=")
        XCTAssertEqual(sent.args["caption"], "look")
        XCTAssertNil(fixture.transport.last("message", "send"))
    }

    func testTwoPicturesGoAsOneAlbumWithTheCaption() async throws {
        let fixture = try await makeWorkingService()
        let account = try BareJID("ann@example.org")
        let pictures = ["a.png", "b.png"].map {
            PickedAttachment(source: .file(fixture.file), name: $0, mime: "image/png", size: 5)
        }

        try await fixture.service.sendAlbum(pictures, caption: "trip", account: account, chat: Self.room)

        let album = try XCTUnwrap(fixture.transport.last("message", "send_album"))
        XCTAssertEqual(album.args["chat"], .string(Self.room))
        XCTAssertEqual(album.args["caption"], "trip")
        let files = album.args["files"].arrayValue
        XCTAssertEqual(files.map { $0["name"] }, ["a.png", "b.png"])
        XCTAssertEqual(files.first?["url"], "https://up.example.org/get/a.txt")
        XCTAssertEqual(files.first?["hash"], "LPJNul+wow4m6DsqxbninhsWHlwfp0JecwQzYpOLmCQ=")
        XCTAssertNil(fixture.transport.last("message", "send_file"))
        let left = await fixture.service.pendingUploads(account: account, chat: Self.room)
        XCTAssertTrue(left.isEmpty)
    }

    func testAFailedUploadIsListedUnderTheRoomsChatNotItsBareJID() async throws {
        // An http slot is refused before anything is PUT.
        let fixture = try await makeService { frame in
            frame.method == "upload_slot" ? ["put_url": "http://insecure.example.org/", "get_url": "", "headers": .array([])] : nil
        }
        let account = try BareJID("ann@example.org")

        do {
            try await fixture.service.send(try PickedAttachment.file(fixture.file, temporary: false), account: account, chat: Self.room)
            XCTFail("an insecure slot fails the upload")
        } catch {}

        let inRoom = await fixture.service.pendingUploads(account: account, chat: Self.room)
        XCTAssertEqual(inRoom.map(\.chat), [Self.room])
        let bare = await fixture.service.pendingUploads(account: account, chat: "team@conference.example.org")
        XCTAssertTrue(bare.isEmpty)
        XCTAssertNil(fixture.transport.last("message", "send_file"))
    }
}
