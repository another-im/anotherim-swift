import Foundation
import XCTest
@testable import AnotherIM

/// A picture beside the one open in the viewer loads by itself only as its bubble would: a contact's, under the
/// autofetch switch, the network's size cap and the backend's sender rule; a stranger's or a room's waits for a tap.
final class AttachmentViewerFetchTests: XCTestCase {
    private func makeService(enabled: Bool, cap: Int64) async throws -> (AttachmentService, FakeTransport) {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in
            "\(frame.module) \(frame.method)" == "http download" ? ["status": 404, "path": "", "size": 0, "data": ""] : nil
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AttachmentViewerFetchTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let service = AttachmentService(
            runtime: runtime,
            logger: AppLogger(),
            store: try AttachmentStore(rootURL: root.appendingPathComponent("store")),
            automaticDownloadPolicy: AttachmentAutomaticDownloadPolicy(enabled: enabled, wifiMaximumByteCount: cap, cellularMaximumByteCount: cap)
        )
        return (service, transport)
    }

    private func picture(size: Int) -> TackyAttachment {
        TackyAttachment(["url": "https://files.example.net/a.jpg", "mime": "image/jpeg", "name": "a.jpg", "size": .number(Double(size))])
    }

    private func message(outgoing: Bool) -> TackyMessage {
        TackyMessage(["timestamp": 1_000_000, "id": "m1", "is_outgoing": .bool(outgoing), "jid": "bob@example.org", "from_jid": outgoing ? "" : "bob@example.org"])
    }

    private func fetchNeighbour(size: Int, enabled: Bool = true, isContact: Bool, outgoing: Bool = false) async throws -> FakeTransport {
        let (service, transport) = try await makeService(enabled: enabled, cap: 1000)
        await service.fetchNeighbour(
            picture(size: size),
            of: message(outgoing: outgoing),
            account: try BareJID("ann@example.org"),
            chat: try BareJID("bob@example.org"),
            isContact: isContact
        )
        return transport
    }

    func testAContactsNeighbourIsFetchedUnderTheBackendsSenderRule() async throws {
        let transport = try await fetchNeighbour(size: 500, isContact: true)
        let sent = try XCTUnwrap(transport.last("http", "download"))
        XCTAssertEqual(sent.args["auto"], 1)
        XCTAssertEqual(sent.args["from"], "bob@example.org")
        XCTAssertEqual(sent.args["max_bytes"].intValue, 1000)
    }

    func testAStrangersOrARoomsNeighbourWaitsForATap() async throws {
        let transport = try await fetchNeighbour(size: 500, isContact: false)
        XCTAssertNil(transport.last("http", "download"))
    }

    func testOwnPictureIsFetchedAsInItsBubble() async throws {
        let transport = try await fetchNeighbour(size: 500, isContact: false, outgoing: true)
        XCTAssertNotNil(transport.last("http", "download"))
    }

    func testAContactsNeighbourOverTheCapWaitsForATap() async throws {
        let transport = try await fetchNeighbour(size: 5000, isContact: true)
        XCTAssertNil(transport.last("http", "download"))
    }

    func testAContactsNeighbourWaitsForATapWithTheSwitchOff() async throws {
        let transport = try await fetchNeighbour(size: 500, enabled: false, isContact: true)
        XCTAssertNil(transport.last("http", "download"))
    }
}
