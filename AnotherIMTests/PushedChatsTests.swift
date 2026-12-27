@testable import AnotherIM
import SwiftfulRouting
import SwiftUI
import XCTest

/// the phone's stack over the list, in a real navigation stack
@MainActor
final class PushedChatsTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private var env = AppEnvironment.makeForTesting(transport: FakeTransport())
    private var window: UIWindow?
    private var router: AnyRouter?

    override func setUp() async throws {
        let symbol = try XCTUnwrap(dlsym(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), "_AXSSetAutomationEnabled"))
        unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Void).self)(1)
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": [.string("me@example.org")]
            case "otr start": "ann@example.org/Phone"
            case "presence resources": ["Phone": ["show": "available", "client": ["features": ["urn:xmpp:otr:0"]]]]
            default: .null
            }
        }
        env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        window = verifyWindow(
            RouterView { router in
                Text("The list").onAppear { self.router = router }
            }
            .environmentObject(env)
            .environmentObject(env.avatars)
        )
        await verifySettles { self.router != nil }
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        router = nil
    }

    private var depth: Int { (window?.rootViewController?.stack?.viewControllers.count ?? 0) - 1 }
    private var top: ChatViewModel? { PushedChats.pages.last?.chat }

    private func chat(_ jid: String) throws -> ChatViewModel {
        ChatViewModel(appEnv: env, owner: owner, peer: try BareJID(jid))
    }

    private func secret() throws -> ChatViewModel {
        try XCTUnwrap(ChatViewModel(appEnv: env, owner: owner, privateChat: .secret(jid: "ann@example.org/Phone", name: "Ann")))
    }

    private func open(_ chat: ChatViewModel, replacing: Bool = false) async throws {
        try XCTUnwrap(router).showChat(in: nil, replacing: replacing, chat)
        try await rest()
    }

    func testRoundAndRoundTheDepthIsBounded() async throws {
        for _ in 0 ..< 4 {
            for jid in ["room@example.org", "ann@example.org", "bob@example.org"] {
                try await open(chat(jid))
                XCTAssertEqual(top?.peer.rawValue, jid)
                XCTAssertLessThanOrEqual(depth, 2)
                XCTAssertEqual(depth, PushedChats.pages.count)
            }
        }
    }

    func testTheOneBelowIsGoneBackTo() async throws {
        let room = try chat("room@example.org")
        try await open(room)
        try await open(chat("ann@example.org"))
        XCTAssertEqual(depth, 2)
        try await open(chat("room@example.org"))
        XCTAssertEqual(depth, 1)
        XCTAssertTrue(top === room, "with its place")

        try await open(chat("ann@example.org"))
        let landing = try chat("room@example.org")
        landing.landingTimestamp = 7
        try await open(landing)
        XCTAssertEqual(depth, 1)
        XCTAssertTrue(top === landing, "it goes to its message")
    }

    func testBackTakesTheChatOff() async throws {
        try await open(chat("ann@example.org"))
        window?.rootViewController?.stack?.popViewController(animated: true)
        try await rest()
        XCTAssertEqual(depth, 0)
        XCTAssertTrue(PushedChats.pages.isEmpty)
        try await open(chat("ann@example.org"))
        XCTAssertEqual(depth, 1)
    }

    /// the buttons themselves: the header, the contact's page, Start secret chat, the header, the page, Open chat
    func testTheContactPageAndTheSecretChatInCircles() async throws {
        try await open(chat("ann@example.org"))
        for _ in 0 ..< 3 {
            try await press("chat.header.info", until: "Start secret chat")
            try await press("Start secret chat") { self.top?.isSecretChat == true }
            XCTAssertEqual(depth, 1)
            try await press("chat.header.info", until: "Open chat")
            try await press("Open chat") { self.top?.isSecretChat == false }
            XCTAssertEqual(depth, 1)
        }
        let same = top
        try await press("chat.header.info", until: "Open chat")
        try await press("Open chat") { self.window?.rootViewController?.presentedViewController == nil }
        XCTAssertTrue(top === same, "opened over this chat, the page only goes")
    }

    private func press(_ label: String, until next: String) async throws {
        try await press(label) { self.window?.button(next) != nil }
    }

    private func press(_ label: String, _ done: () -> Bool) async throws {
        await verifySettles { self.window?.button(label) != nil }
        XCTAssertTrue(try XCTUnwrap(window?.button(label), label).accessibilityActivate(), label)
        await verifySettles(done)
        try await rest()
    }

    /// until no move of the stack is going on
    private func rest() async throws {
        try await Task.sleep(for: .milliseconds(500))
        await verifySettles {
            self.window?.rootViewController?.stack?.transitionCoordinator == nil && self.window?.rootViewController?.presentedViewController?.isBeingDismissed != true
        }
        try await Task.sleep(for: .milliseconds(300))
    }
}

private extension UIViewController {
    var stack: UINavigationController? {
        self as? UINavigationController ?? children.lazy.compactMap(\.stack).first
    }
}

private extension NSObject {
    @MainActor
    func button(_ label: String) -> NSObject? {
        let identifier = responds(to: #selector(getter: UIAccessibilityIdentification.accessibilityIdentifier)) ? value(forKey: "accessibilityIdentifier") as? String : nil
        if accessibilityLabel == label || identifier == label, accessibilityTraits.contains(.button) { return self }
        let inside = (accessibilityElements ?? []).compactMap { $0 as? NSObject } + ((self as? UIView)?.subviews ?? [])
        for element in inside {
            if let found = element.button(label) { return found }
        }
        return nil
    }
}
