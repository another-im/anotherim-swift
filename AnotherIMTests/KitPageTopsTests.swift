import SwiftUI
import XCTest
@testable import AnotherIM

/// Each page swiped through under a list keeps its own place (`KitPageTops`, `kitPageSwipe`).
@MainActor
final class KitPageTopsTests: XCTestCase {
    func testAPageIsAtItsStartUntilScrolledAndKeepsItsOwnPlace() {
        let tops = KitPageTops(shown: "all")
        tops.scrolled("all", to: 300)
        XCTAssertEqual(tops.show("groups"), 0)
        tops.scrolled("groups", to: 120)
        XCTAssertEqual(tops.show("all"), 300)
        XCTAssertEqual(tops.top(of: "groups"), 120)
    }

    func testAnOffsetToldBeforeThePageIsShownIsNobodys() {
        let tops = KitPageTops(shown: "all")
        tops.scrolled("all", to: 300)
        tops.scrolled("groups", to: 40)
        XCTAssertEqual(tops.show("groups"), 0)
        XCTAssertEqual(tops.top(of: "all"), 300)
    }

    func testAPullPastTheStartIsTheStart() {
        let tops = KitPageTops(shown: "all")
        tops.scrolled("all", to: -60)
        XCTAssertEqual(tops.top(of: "all"), 0)
    }

    // MARK: - On the screen

    func testTheListStandsWhereEachPageWasLeft() async throws {
        let (pages, scroll) = try await host()
        try await scrolls(scroll, to: 900)
        try await shows("groups", on: pages, scroll, at: 0)
        try await scrolls(scroll, to: 400)
        try await shows("all", on: pages, scroll, at: 900)
        try await shows("groups", on: pages, scroll, at: 400)
    }

    func testAListGrownShorterStandsAtItsEnd() async throws {
        let (pages, scroll) = try await host()
        try await scrolls(scroll, to: 2000)
        try await shows("groups", on: pages, scroll, at: 0)
        pages.counts["all"] = 20
        try await shows("all", on: pages, scroll, at: 20 * PagedList.row - scroll.bounds.height + scroll.adjustedContentInset.top + scroll.adjustedContentInset.bottom)
        pages.counts["all"] = 2
        try await shows("groups", on: pages, scroll, at: 0)
        try await shows("all", on: pages, scroll, at: 0)
    }

    func testAPageTakenToItsStartStaysThere() async throws {
        let (pages, scroll) = try await host()
        try await scrolls(scroll, to: 500)
        try await shows("groups", on: pages, scroll, at: 0)
        try await scrolls(scroll, to: 500)
        try await shows("all", on: pages, scroll, at: 500)
        pages.topRequests += 1
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(top(scroll), 0, accuracy: 1)
        try await shows("groups", on: pages, scroll, at: 500)
        try await shows("all", on: pages, scroll, at: 0)
    }

    private func top(_ scroll: UIScrollView) -> CGFloat {
        scroll.contentOffset.y + scroll.adjustedContentInset.top
    }

    private func scrolls(_ scroll: UIScrollView, to top: CGFloat) async throws {
        scroll.setContentOffset(CGPoint(x: 0, y: top - scroll.adjustedContentInset.top), animated: false)
        try await Task.sleep(for: .milliseconds(200))
    }

    private func shows(_ page: String, on pages: Pages, _ scroll: UIScrollView, at expected: CGFloat, line: UInt = #line) async throws {
        pages.selection = page
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(top(scroll), expected, accuracy: 1, page, line: line)
    }

    private func host() async throws -> (Pages, UIScrollView) {
        let pages = Pages()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: PagedList(pages: pages))
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))
        return try (pages, XCTUnwrap(Self.scrollView(in: window)))
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        view as? UIScrollView ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }
}

private final class Pages: ObservableObject {
    @Published var selection = "all"
    @Published var counts = ["all": 60, "groups": 40]
    @Published var topRequests = 0
}

private struct PagedList: View {
    static let row: CGFloat = 76
    @ObservedObject var pages: Pages

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0).id("top")
                    rows(pages.selection)
                }
            }
            .kitPageSwipe(pages: ["all", "groups"], selection: pages.selection, onSelect: { pages.selection = $0 }, neighbor: rows)
            .onChange(of: pages.topRequests) { withAnimation(SharedStyle.Motion.bar) { proxy.scrollTo("top", anchor: .top) } }
        }
        .safeAreaInset(edge: .top, spacing: 0) { Color.gray.frame(height: 90) }
    }

    private func rows(_ page: String) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(0 ..< (pages.counts[page] ?? 0), id: \.self) { index in
                Text("\(page) \(index)").frame(maxWidth: .infinity).frame(height: Self.row)
            }
        }
    }
}
