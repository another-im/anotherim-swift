import SwiftUI
import XCTest
@testable import AnotherIM

@MainActor
final class KitTextCapTests: XCTestCase {
    private func height(_ view: some View, _ size: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: view.dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: 393, height: 2000)).height
    }

    private func bar(strip: Bool) -> some View {
        KitBarView(
            background: .clear, titleLeads: true, showsSeparator: false, leading: { KitBackButton {} },
            title: { KitBarTitle(title: "Name", subtitle: "Last seen recently") }, trailing: { KitBarButton(systemImage: "phone", label: "Call") {} },
            strip: { Text(verbatim: strip ? "Encryption disabled" : "").frame(height: strip ? nil : 0) }
        )
    }

    func testTheBarsRowStopsAtTheLargestPlainSizeAndItsStripGrowsOn() {
        let row = height(bar(strip: false), .xxxLarge)
        XCTAssertGreaterThan(row, height(bar(strip: false), .xSmall))
        XCTAssertEqual(height(bar(strip: false), .accessibility5), row)
        XCTAssertGreaterThan(height(bar(strip: true), .accessibility5) - row, height(bar(strip: true), .xxxLarge) - row)
    }

    func testTheComposersColumnStopsWhereItsGlyphsDo() {
        struct Square: View {
            @ScaledMetric(relativeTo: .body) var side = SharedStyle.Size.hitTarget
            var body: some View { Color.clear.frame(width: side, height: side) }
        }
        XCTAssertEqual(height(Square().kitTextCap(), .accessibility5), ChatComposer.largestColumn, accuracy: 0.5)
    }

    func testAMenuOpenedUnderTheCapHasTheWholeSize() throws {
        final class Seen { var size: DynamicTypeSize?; var full: DynamicTypeSize? }
        struct Reader: View {
            @Environment(\.dynamicTypeSize) var size
            @Environment(\.kitFullTypeSize) var full
            let seen: Seen
            var body: some View {
                seen.size = size
                seen.full = full
                return Color.clear.frame(width: 1, height: 1)
            }
        }
        let capped = Seen()
        _ = height(Reader(seen: capped).kitTextCap().kitTextCap(), .accessibility3)
        XCTAssertEqual(capped.size, .xxxLarge)
        XCTAssertEqual(capped.full, .accessibility3)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        var environment = EnvironmentValues()
        environment.dynamicTypeSize = .xxxLarge
        environment.kitFullTypeSize = .accessibility3
        let seen = Seen()
        let cover = KitMenuCover()
        cover.open(Reader(seen: seen), environment: environment, in: window) {}
        defer { cover.close() }
        let deadline = Date().addingTimeInterval(3)
        while seen.size == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(seen.size, .accessibility3)
        XCTAssertNil(seen.full)
    }
}
