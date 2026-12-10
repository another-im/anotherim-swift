import SwiftUI
import XCTest
@testable import AnotherIM

private let historyAccount = "me@example.org"

private func historyDevice(_ id: Int, _ label: String, allowed: String, key: String) -> JSONValue {
    [
        "device": .number(Double(id)), "label": .string(label), "fingerprint": .string(key), "allowed": .string(allowed),
        "asked": false, "jid": "", "kept": 0, "pull": "none", "waiting": false
    ]
}

/// The history an account's devices share, its page and the question, drawn from a fake server's answers
/// (UIShots.swift).
@MainActor
final class HistorySyncShotsTests: XCTestCase {
    override static var defaultTestSuite: XCTestSuite {
        UIShots.isOn ? super.defaultTestSuite : XCTestSuite(name: "HistorySyncShotsTests (off)")
    }

    func testThePageAndTheQuestion() async throws {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "history status":
                return ["mode": "ask", "online": 2, "pulling": false, "unreadable": 0, "verified": 2, "waiting": [7]]

            case "history devices":
                return [
                    historyDevice(7, "Laptop", allowed: "yes", key: "a1b2c3d4e5f60718"),
                    historyDevice(9, "", allowed: "ask", key: "ffeeddccbbaa0099")
                ]

            default:
                return ""
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let owner = try BareJID(historyAccount)
        let sync = HistorySync(api: { try? env.api() }, confirm: { _ in true })
        await sync.load(owner)
        XCTAssertEqual(sync.summary(owner), "On · 1 of 2")
        XCTAssertEqual(sync.line(owner), .waiting(name: "Laptop"))

        let size = CGSize(width: 393, height: 560)
        try await UIShots.shoot("settings/history-sync", env: env, size: size) {
            HistorySyncPage(sync: sync, account: owner) {}
        }
        try await UIShots.shoot("settings/history-sync-row", env: env, size: CGSize(width: 393, height: 200)) {
            List { HistorySyncRow(sync: sync, account: owner) {} }
        }

        sync.handle(XMPPEvent(TackyEvent(module: "history", name: "<Asked>", args: [
            "acc": .string(historyAccount), "device": 9, "label": "", "fingerprint": "ffee ddcc bbaa 0099"
        ])))
        let ask = try XCTUnwrap(sync.pending)
        XCTAssertEqual(
            HistoryAskQuestion.message(ask, notice: ""),
            "Device 9 (ffeeddcc), a device of me@example.org you verified, asks for the messages kept here. You will be asked to confirm it is you."
        )
        try await UIShots.shoot("settings/history-ask", env: env, size: size) {
            HistorySyncPage(sync: sync, account: owner) {}
                .modifier(HistoryAskQuestion(sync: sync, isActive: true))
        }
        sync.later()
        XCTAssertNil(sync.pending)
    }
}
