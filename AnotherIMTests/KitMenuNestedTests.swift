@testable import AnotherIM
import SwiftfulRouting
import SwiftUI
import XCTest

/// a menu opened in a sheet stays one showing of its content while the screen under the sheet is drawn again, as the
/// chat under its keys was right after launch
@MainActor
final class KitMenuNestedTests: XCTestCase {
    final class Counts: ObservableObject {
        @Published var tick = 0
        var appears = 0
        var disappears = 0
    }

    struct Inner: View {
        let counts: Counts
        @State private var cover = KitMenuCover()
        @Environment(\.self) private var environment

        var body: some View {
            List {
                Text("row")
                    .onAppear {
                        let menu = Color.clear
                            .onAppear { counts.appears += 1 }
                            .onDisappear { counts.disappears += 1 }
                        cover.open(menu, environment: environment, in: nil) {}
                    }
            }
        }
    }

    struct Chat: View {
        @ObservedObject var counts: Counts
        @Environment(\.router) private var router
        @State private var opened = false

        var body: some View {
            VStack {
                Text("tick \(counts.tick)")
            }
            .onAppear {
                guard !opened else { return }
                opened = true
                router.showScreen(.sheet) { _ in Inner(counts: counts) }
            }
        }
    }

    struct Root: View {
        @ObservedObject var counts: Counts

        var body: some View {
            let tick = counts.tick
            RouterView { _ in Chat(counts: counts).tag(tick) }
        }
    }

    func testAMenuInASheetKeepsItsContentWhileTheScreenUnderTheSheetRedraws() {
        let counts = Counts()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: Root(counts: counts))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(2.5))
        let before = counts.appears
        for step in 1 ... 6 {
            counts.tick = step
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        XCTAssertEqual(before, 1)
        XCTAssertEqual(counts.appears, 1)
        XCTAssertEqual(counts.disappears, 0)
    }
}
