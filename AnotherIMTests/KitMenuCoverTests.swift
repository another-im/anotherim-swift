import SwiftUI
import UIKit
import XCTest
@testable import AnotherIM

/// The own menu stands in a window of its own over the opener's, not presented over it: a presentation hid the keyboard
/// of the field under it and the row under the lifted copy went down with it.
@MainActor
final class KitMenuCoverTests: XCTestCase {
    private let window = CGRect(x: 0, y: 0, width: 402, height: 874)

    func testTheMenuStandsClearOfTheKeyboardAboveTheSafeAreasFoot() {
        let keyboard = CGRect(x: 0, y: 538, width: 402, height: 336)
        XCTAssertEqual(KitScreenKeyboard.overlap(keyboard, window: window, safeBottom: 34), 302)
    }

    func testAKeyboardDownOrGoneCoversNothing() {
        XCTAssertEqual(KitScreenKeyboard.overlap(CGRect(x: 0, y: 874, width: 402, height: 336), window: window, safeBottom: 34), 0, "gone below the screen")
        XCTAssertEqual(KitScreenKeyboard.overlap(.zero, window: window, safeBottom: 34), 0, "never shown")
    }

    func testABarNoTallerThanTheSafeAreasFootCoversNothing() {
        XCTAssertEqual(KitScreenKeyboard.overlap(CGRect(x: 0, y: 850, width: 402, height: 24), window: window, safeBottom: 34), 0)
    }

    func testTheMenuOpensInAWindowOverTheOpenersAndLeavesWithIt() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let scene, let opener = scene.windows.first else { return XCTFail("no window to open over") }
        let presented = opener.rootViewController?.presentedViewController
        let cover = KitMenuCover()
        var closed = false
        cover.open(Color.clear, environment: EnvironmentValues(), in: opener) { closed = true }
        XCTAssertTrue(cover.isOpen)
        let over = scene.windows.filter { $0 !== opener && $0.windowLevel == opener.windowLevel + 0.5 }
        XCTAssertEqual(over.count, 1)
        XCTAssertTrue(opener.rootViewController?.presentedViewController === presented, "nothing presented over the opener")
        cover.close()
        XCTAssertFalse(cover.isOpen)
        XCTAssertTrue(closed)
        XCTAssertTrue(scene.windows.filter { $0.windowLevel == opener.windowLevel + 0.5 }.isEmpty)
    }

    /// the last lines of a menu that fits over the keyboard were under it until scrolled to
    func testOverTheKeyboardTheMenuOpensAtItsFoot() async throws {
        for isOverKeyboard in [true, false] {
            let menu = KitLiftOverlay(
                source: CGRect(x: 12, y: 200, width: 280, height: 500),
                entries: (0 ..< 8).map { .item(KitMenuItem(id: "\($0)", title: "Line")) }, onDismiss: {}, lifted: { Color.red }
            )
            let host = UIHostingController(rootView: menu.environment(KitMenuKeys(isOverKeyboard: isOverKeyboard)))
            host.additionalSafeAreaInsets.bottom = 302
            let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            try await Task.sleep(for: .seconds(1.5))
            let scroll = try XCTUnwrap(Self.scrolls(in: window).first { $0.bounds.width == window.bounds.width })
            let past = scroll.contentSize.height - scroll.bounds.height
            XCTAssertGreaterThan(past, 100)
            XCTAssertEqual(scroll.contentOffset.y, isOverKeyboard ? past : 0, accuracy: 1)
        }
    }

    /// opened as a held message opens it, by the cover and with the opener's own environment
    func testTheCoverTellsItsMenuOfTheKeyboard() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let place = KitWindowFrame()
        let opener = UIWindow(windowScene: scene)
        opener.rootViewController = UIHostingController(rootView: Color.clear.background(KitWindowFrameProbe(frame: place)))
        opener.makeKeyAndVisible()
        defer { opener.isHidden = true }
        try await Task.sleep(for: .seconds(0.5))
        let cover = KitMenuCover()
        var closed = false
        Self.tellKeyboard(CGRect(x: 0, y: opener.bounds.height - 336, width: opener.bounds.width, height: 336))
        defer { Self.tellKeyboard(.zero) }
        let menu = KitLiftOverlay(
            source: CGRect(x: 12, y: 200, width: 280, height: 500),
            entries: (0 ..< 8).map { .item(KitMenuItem(id: "\($0)", title: "Line")) }, onDismiss: { closed = true }, lifted: { Color.red }
        )
        cover.open(menu, environment: place.environment, in: opener) {}
        defer { cover.close() }
        try await Task.sleep(for: .seconds(1.5))
        let over = try XCTUnwrap(scene.windows.first { $0 !== opener && $0.windowLevel == opener.windowLevel + 0.5 })
        let scroll = try XCTUnwrap(Self.scrolls(in: over).first { $0.bounds.width == over.bounds.width })
        let past = scroll.contentSize.height - scroll.bounds.height
        XCTAssertGreaterThan(past, 100)
        XCTAssertEqual(scroll.contentOffset.y, past, accuracy: 1)
        let host = try XCTUnwrap(over.rootViewController)
        let escape = try XCTUnwrap(host.keyCommands?.first { $0.input == UIKeyCommand.inputEscape }?.action)
        host.perform(escape)
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertTrue(closed, "Esc closes it")
    }

    private static func tellKeyboard(_ frame: CGRect) {
        NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil, userInfo: [UIResponder.keyboardFrameEndUserInfoKey: frame])
    }

    /// the reactions stay in sight over the scrolled menu; opened, they are at the top, and closed the menu is whole again
    func testTheOpenBarIsAtTheTopAndTheMenuComesBack() async throws {
        let expander = Expander()
        let menu = KitLiftOverlay(
            source: CGRect(x: 12, y: 200, width: 280, height: 500),
            entries: [.bar("bar", AnyView(BarProbe(expander: expander)))] + (0 ..< 6).map { .item(KitMenuItem(id: "\($0)", title: "Line")) },
            onDismiss: {}, lifted: { Color.red }
        )
        let host = UIHostingController(rootView: menu.environment(KitMenuKeys(isOverKeyboard: true)))
        host.additionalSafeAreaInsets.bottom = 302
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1.5))
        let scroll = try XCTUnwrap(Self.scrolls(in: window).first { $0.bounds.width == window.bounds.width })
        let opened = scroll.contentOffset.y
        XCTAssertGreaterThan(opened, 100)
        let top = window.safeAreaInsets.top + SharedStyle.Space.x8
        XCTAssertEqual(expander.frame.minY, top, accuracy: 1, "the bar stays")
        for (offset, name) in [(0, "open"), (opened, "closed")] {
            expander.expand()
            try await Task.sleep(for: .seconds(1.5))
            XCTAssertEqual(scroll.contentOffset.y, offset, accuracy: 1, name)
            XCTAssertEqual(expander.frame.minY, top, accuracy: 1, name)
        }
    }

    /// "Encrypted (OMEMO)" beside its tick: two lines, with room over and under them
    func testALineOfTwoRowsKeepsItsRoom() async throws {
        var height = CGFloat.zero
        let item = KitMenuItem(id: "lock", title: "Encrypted (OMEMO)", systemImage: "lock", isChecked: true)
        let panel = KitMenuPanel(entries: [.item(item)], onNaturalSize: { height = $0.height }, onDismiss: {})
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: panel.environment(\.dynamicTypeSize, .large))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(1))
        let words = 2 * UIFont.systemFont(ofSize: 17).lineHeight
        XCTAssertGreaterThanOrEqual(height, words + 2 * SharedStyle.Space.x4 + 2 * SharedStyle.Space.x8)
    }

    private static func scrolls(in view: UIView) -> [UIScrollView] {
        view.subviews.flatMap { ($0 as? UIScrollView).map { [$0] } ?? scrolls(in: $0) }
    }
}

@MainActor
private final class Expander {
    var expand = KitMenuExpand()
    var frame = CGRect.zero
}

private struct BarProbe: View {
    let expander: Expander
    @Environment(\.kitMenuExpand) private var expand

    var body: some View {
        expander.expand = expand
        return Color.blue
            .frame(width: 300, height: expand.isExpanded ? 300 : 52)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { expander.frame = $0 }
    }
}
