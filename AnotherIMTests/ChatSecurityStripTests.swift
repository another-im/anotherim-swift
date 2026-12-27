import SwiftUI
import XCTest
@testable import AnotherIM

/// The narrow strip under the chat's bar: its words, and one line of small text, thinner than a finger but
/// taking a finger's touch.
@MainActor
final class ChatSecurityStripTests: XCTestCase {
    private func strip(_ state: ChatSecurityState) -> ChatScreenSecurityStatusView {
        ChatScreenSecurityStatusView(state: state) {}
    }

    func testItSaysWhyTheChatIsNotPlainlyEncrypted() {
        XCTAssertEqual(strip(.disabled).text, "Encryption disabled for this chat")
        XCTAssertEqual(strip(.bridged).text, "Not end-to-end encrypted")
        XCTAssertEqual(strip(.noDevices).text, "No encryption-capable devices")
        XCTAssertEqual(strip(.review).text, "Review encryption keys")
        XCTAssertEqual(strip(.loading).text, "Encryption state is loading…")
    }

    func testEncryptionOffIsOneColourInTheStripAndTheLock() {
        XCTAssertEqual(strip(.disabled).color, ChatHeaderPadlock.off.tint)
        XCTAssertEqual(strip(.bridged).color, SharedStyle.Colors.Status.notEncrypted)
        XCTAssertEqual(strip(.noDevices).color, SharedStyle.Colors.Status.red)
        XCTAssertEqual(strip(.review).color, SharedStyle.Colors.Status.orange)
        XCTAssertEqual(strip(.loading).color, SharedStyle.Colors.Status.yellow)
    }

    func testItIsOneLineThinnerThanAFinger() {
        let line = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).lineHeight
        for state in [ChatSecurityState.disabled, .noDevices, .review, .loading] {
            let host = UIHostingController(rootView: strip(state).dynamicTypeSize(.large))
            let height = host.sizeThatFits(in: CGSize(width: 320, height: 1000)).height
            XCTAssertEqual(height, line + 2 * SharedStyle.Space.x4, accuracy: 1, "\(state)")
            XCTAssertLessThan(height, SharedStyle.Size.hitTarget)
        }
    }

    /// over a UIKit view, as the strip is over the list: what it does not take is that view's
    func testItsTouchIsAFingersHighOverWhatStandsUnderIt() async throws {
        let under = UIView()
        let root = VStack(spacing: 0) {
            strip(.disabled)
            Under(view: under)
        }
        .ignoresSafeArea()
        let host = UIHostingController(rootView: root)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 300))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        await waitUntil { await MainActor.run { under.bounds.height > 0 } }

        let edge = under.convert(CGPoint.zero, to: host.view).y
        XCTAssertLessThan(edge, SharedStyle.Size.hitTarget)
        func takes(_ y: CGFloat) -> Bool { host.view.hitTest(CGPoint(x: 20, y: y), with: nil) !== under }
        XCTAssertTrue(takes(edge - 1))
        XCTAssertTrue(takes(SharedStyle.Size.hitTarget - 1))
        XCTAssertFalse(takes(SharedStyle.Size.hitTarget + 1))
    }

    private struct Under: UIViewRepresentable {
        let view: UIView

        func makeUIView(context _: Context) -> UIView { view }
        func updateUIView(_: UIView, context _: Context) {}
    }
}
