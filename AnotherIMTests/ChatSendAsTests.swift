@testable import AnotherIM
import SwiftUI
import XCTest

final class ChatSendAsTests: XCTestCase {
    private let ann = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let bob = try! BareJID("bob@example.org") // swiftlint:disable:this force_try
    private let eve = try! BareJID("eve@example.org") // swiftlint:disable:this force_try

    func testOneAccountHasNoOther() {
        XCTAssertEqual(ChatSendAs.others(owner: ann, enabled: [ann], connected: [], holding: []), [])
    }

    func testOnlyConnectedAccountsWithThisChatAreOffered() {
        let found = ChatSendAs.others(owner: ann, enabled: [ann, bob, eve], connected: [bob, eve], holding: [eve])
        XCTAssertEqual(found, [eve])
    }

    func testAnAccountOfflineIsNotOfferedThoughItHasTheChat() {
        XCTAssertEqual(ChatSendAs.others(owner: ann, enabled: [ann, bob], connected: [], holding: [bob]), [])
    }
}

/// A pushed chat's place: the chat under it reads one object for the push's life, so a redrawn push does not
/// draw the chat again, and sending as another account puts that account's chat in its place.
@MainActor
final class ChatReplacerTests: XCTestCase {
    private final class Ticks: ObservableObject {
        @Published var count = 0
    }

    private final class Passes {
        var count = 0
    }

    private struct Reader: View {
        @Environment(\.replaceChat) private var replaceChat
        let passes: Passes

        var body: some View {
            passes.count += 1
            return Color.clear.frame(width: 10, height: 10)
        }
    }

    private struct Push: View {
        @ObservedObject var ticks: Ticks
        let place: ChatReplacer
        let passes: Passes

        var body: some View {
            VStack {
                Text("\(ticks.count)")
                Reader(passes: passes)
                    .environment(\.replaceChat, place)
            }
        }
    }

    private func model(_ owner: String) throws -> ChatViewModel {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        return ChatViewModel(appEnv: env, owner: try BareJID(owner), peer: try BareJID("ann@example.org"))
    }

    func testARedrawnPushDoesNotDrawTheChatAgain() throws {
        let ticks = Ticks()
        let passes = Passes()
        let place = ChatReplacer(try model("me@example.org"))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        window.rootViewController = UIHostingController(rootView: Push(ticks: ticks, place: place, passes: passes))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertGreaterThan(passes.count, 0)
        // the first redraw may still be swiftui settling the new tree; from then on a redraw is the push's alone
        ticks.count += 1
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let first = passes.count
        for _ in 0 ..< 5 {
            ticks.count += 1
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertEqual(passes.count, first, "the push drawn again drew the chat under it again")
    }

    func testSendingAsAnotherAccountPutsItsChatInThePlace() throws {
        let first = try model("me@example.org")
        let other = try model("work@example.org")
        let place = ChatReplacer(first)
        var changes = 0
        let watch = place.objectWillChange.sink { changes += 1 }
        place.replace(with: other)
        XCTAssertTrue(place.chat === other)
        XCTAssertEqual(changes, 1)
        watch.cancel()
    }
}
