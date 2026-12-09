import SwiftUI
import XCTest
@testable import AnotherIM

/// The own menu opened from a row's button, as the cover draws it (UIShots.swift).
@MainActor
final class KitMenuButtonShotsTests: XCTestCase {
    override static var defaultTestSuite: XCTestSuite {
        UIShots.isOn ? super.defaultTestSuite : XCTestSuite(name: "KitMenuButtonShotsTests (off)")
    }

    func testTheMenuByItsButton() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let entries: [KitMenuEntry] = [
            .item(KitMenuItem(id: "verified", title: "Verified", subtitle: "checked by you", isChecked: true)),
            .item(KitMenuItem(id: "accepted", title: "Accepted", subtitle: "trusted, not checked")),
            .item(KitMenuItem(id: "untrusted", title: "Not trusted", role: .destructive))
        ]
        let source = CGRect(x: 393 - 16 - 44, y: 180, width: 44, height: 36)
        XCTAssertTrue(KitMenuButtonSide.isTrailing(source, in: CGRect(origin: .zero, size: UIShots.phone)))
        XCTAssertFalse(KitMenuButtonSide.isTrailing(CGRect(x: 16, y: 0, width: 44, height: 44), in: CGRect(origin: .zero, size: UIShots.phone)))
        try await UIShots.shoot("kit/menu-button", env: env, size: CGSize(width: 393, height: 520)) {
            ZStack {
                List {
                    ForEach(["general", "garden", "night shift", "seed bank"], id: \.self) { KitRow($0) }
                }
                KitLiftOverlay(source: source, trailing: true, entries: entries, onDismiss: {}, lifted: {
                    Image(systemName: "ellipsis")
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                })
            }
        }
    }
}
