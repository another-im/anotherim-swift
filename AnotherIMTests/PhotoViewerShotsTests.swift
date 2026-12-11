import SwiftUI
import XCTest
@testable import AnotherIM

private func viewerRow(_ stamp: Int64, _ name: String, from: String, words: String) -> JSONValue {
    let file: JSONValue = ["url": .string("https://files.example.org/\(name)"), "mime": "image/jpeg", "type": "image", "name": .string(name)]
    return [
        "timestamp": .number(Double(stamp)), "id": .string("m\(stamp)"), "from_jid": .string(from), "nick": .string(from),
        "content": ["type": "media", "body": "", "caption": .string(words), "attachments": [file]]
    ]
}

/// a picture drawn here, in place of a file from a server
@MainActor
private func viewerPicture(_ size: CGSize, _ top: UIColor, _ bottom: UIColor) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: size, format: format).image { context in
        let colors = [top.cgColor, bottom.cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
        UIColor.white.withAlphaComponent(0.85).setFill()
        context.cgContext.fillEllipse(in: CGRect(x: size.width * 0.6, y: size.height * 0.15, width: size.width * 0.18, height: size.width * 0.18))
    }
}

/// The photo viewer and the version under About drawn from fake data (UIShots.swift).
@MainActor
final class PhotoViewerShotsTests: XCTestCase {
    override static var defaultTestSuite: XCTestSuite {
        UIShots.isOn ? super.defaultTestSuite : XCTestSuite(name: "PhotoViewerShotsTests (off)")
    }

    func testTheViewer() async throws {
        let stamp: Int64 = 1_796_000_000_000_000
        let rows: JSONValue = [
            viewerRow(stamp + 2, "roof.jpg", from: "bo", words: "The roof after the rain, before anyone else got up there with a broom"),
            viewerRow(stamp + 1, "small.jpg", from: "ann", words: "")
        ]
        let transport = FakeTransport()
        transport.answerRequests { frame in frame.method == "media" ? rows : .null }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let wide = TackyMessage(rows.arrayValue[0])
        let small = TackyMessage(rows.arrayValue[1])
        let load: PhotoViewerLoader = { item, _ in
            item.attachment.name == "small.jpg"
                ? PhotoViewerPicture(image: viewerPicture(CGSize(width: 180, height: 120), .systemOrange, .systemPink))
                : PhotoViewerPicture(image: viewerPicture(CGSize(width: 1600, height: 1200), .systemTeal, .systemIndigo), fileURL: URL(fileURLWithPath: "/tmp/roof.jpg"))
        }
        for (name, message) in [("viewer", wide), ("viewer-small", small)] {
            let opened = PhotoViewerItem(message: message, attachment: message.attachments[0])
            let source = PhotoViewerSource(opened: opened, api: try env.api(), owner: try BareJID("me@example.org"), chat: "garden@rooms.example.org")
            try await UIShots.shoot("media/\(name)", env: env) {
                PhotoViewerScreen(source: source, openedID: opened.id, load: load, onShowInChat: { _ in }, onClose: {})
            }
            XCTAssertEqual(source.items.count, 2)
        }
    }

    func testThePictureStandsFittedOrInItsOwnSize() {
        let room = CGSize(width: 400, height: 800)
        let large = PhotoViewerPage.restingSize(of: viewerPicture(CGSize(width: 1600, height: 1200), .black, .black), in: room)
        XCTAssertEqual(large, CGSize(width: 400, height: 300))
        XCTAssertEqual(PhotoViewerPage.maximumScale(shown: large, room: room), 3, "three fitted is more than filling")
        let small = PhotoViewerPage.restingSize(of: viewerPicture(CGSize(width: 180, height: 120), .black, .black), in: room)
        XCTAssertEqual(small, CGSize(width: 180, height: 120))
        XCTAssertEqual(PhotoViewerPage.maximumScale(shown: small, room: room), 800.0 / 120, accuracy: 0.001)
    }

    func testTheVersionUnderAbout() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        try await UIShots.shoot("settings/version", env: env, size: CGSize(width: 393, height: 220)) {
            List {
                Section { KitRow("About", showsChevron: true) } footer: { AppVersionRow() }
            }
        }
    }
}
