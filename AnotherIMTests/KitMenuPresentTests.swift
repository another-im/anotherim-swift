@testable import AnotherIM
import SwiftUI
import XCTest

/// the kit's menus are covers presented by an item from a list's row (`KitMenuShown`): one tap, one presentation,
/// however often the row and the list around it are drawn again while the menu is open
@MainActor
final class KitMenuPresentTests: XCTestCase {
    private final class Source: ObservableObject {
        @Published var rows = Array(0 ..< 3)
        @Published var tick = 0
        var presentations = 0
    }

    private struct Shown: Identifiable {
        let id = UUID()
        let lines: [String]
    }

    private struct MenuRow: View {
        @ObservedObject var source: Source
        @State private var shown: Shown?

        var body: some View {
            Text("row \(source.tick)")
                .onAppear { shown = Shown(lines: ["a", "b"]) }
                .fullScreenCover(item: $shown) { shown in
                    Text(shown.lines.joined()).onAppear { source.presentations += 1 }
                }
        }
    }

    private struct Page: View {
        @ObservedObject var source: Source

        var body: some View {
            List {
                ForEach(source.rows, id: \.self) { Text("key \($0) \(source.tick)") }
                if source.rows.count >= 2 {
                    MenuRow(source: source)
                }
            }
        }
    }

    func testAnOpenMenuStaysOnePresentationWhileItsListIsDrawnAgain() {
        let source = Source()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: Page(source: source))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(source.presentations, 1)
        let presented = window.rootViewController?.presentedViewController
        XCTAssertNotNil(presented)

        for step in 1 ... 8 {
            source.tick = step
            source.rows = Array(0 ..< (3 + step))
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        }
        XCTAssertEqual(source.presentations, 1)
        XCTAssertTrue(window.rootViewController?.presentedViewController === presented)
    }
}
