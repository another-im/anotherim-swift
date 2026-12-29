import XCTest
@testable import AnotherIM

/// Settings, About, Licenses: the texts are in the bundle, and `make licences`'s names what the app is built with.
final class LicensesTests: XCTestCase {
    func testTheTextsAreInTheBundle() async throws {
        let app = try await read(.app)
        XCTAssertTrue(app.hasPrefix("Mozilla Public License Version 2.0"))
        let libtacky = try await read(.libtacky)
        XCTAssertTrue(libtacky.contains("GNU GENERAL PUBLIC LICENSE\n                       Version 3"))
    }

    func testTheComponentsNameWhatIsBuiltIn() async throws {
        let components = try await read(.thirdParty)
        for name in ["WebRTC 140", "BoringSSL (in WebRTC)", "SwiftfulRouting 5", "SwiftfulRecursiveUI 1", "swift-collections 1", "SQLCipher 4", "Tcl 9", "Rust standard library"] {
            XCTAssertTrue(components.contains("\n\(name)"), name)
        }
        XCTAssertFalse(components.contains("/Users/"), "a path of the machine it was made on")
    }

    private func read(_ text: LicenseText) async throws -> String {
        let words = await text.read()
        return try XCTUnwrap(words)
    }
}
