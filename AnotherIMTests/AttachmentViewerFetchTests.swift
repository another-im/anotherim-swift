import Foundation
import XCTest
@testable import AnotherIM

/// A picture beside the one open in the viewer loads by itself under the autofetch switch and the network's
/// size cap, from anyone in the chat: the backend is asked for it as for a tap, with the cap.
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

    func testANeighbourWithinTheCapIsFetchedWithoutTheSenderRule() async throws {
        let (service, transport) = try await makeService(enabled: true, cap: 1000)
        await service.fetchNeighbour(picture(size: 500), account: try BareJID("ann@example.org"))
        let sent = try XCTUnwrap(transport.last("http", "download"))
        XCTAssertTrue(sent.args["auto"].isNull)
        XCTAssertTrue(sent.args["from"].isNull)
        XCTAssertEqual(sent.args["max_bytes"].intValue, 1000)
    }

    func testANeighbourOverTheCapWaitsForATap() async throws {
        let (service, transport) = try await makeService(enabled: true, cap: 1000)
        await service.fetchNeighbour(picture(size: 5000), account: try BareJID("ann@example.org"))
        XCTAssertNil(transport.last("http", "download"))
    }

    func testANeighbourWaitsForATapWithTheSwitchOff() async throws {
        let (service, transport) = try await makeService(enabled: false, cap: 1000)
        await service.fetchNeighbour(picture(size: 500), account: try BareJID("ann@example.org"))
        XCTAssertNil(transport.last("http", "download"))
    }
}
