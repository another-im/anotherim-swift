import Foundation
import SwiftUI
import XCTest
@testable import AnotherIM

/// What the app's lifecycle sends the backend, step by step, as it is now: the away and the return on
/// iOS, the Mac's lock, sleep, wake and hidden window, a call answered on a locked store. A change to
/// the lifecycle keeps these transcripts as they are, unless it means to change what they say.
@MainActor
final class LifecycleFixtureTests: XCTestCase {
    private final class Run {
        let env: AppEnvironment
        let transport: FakeTransport
        let store: TieredStore
        var lines: [String] = []

        init(env: AppEnvironment, transport: FakeTransport, store: TieredStore) {
            self.env = env
            self.transport = transport
            self.store = store
        }
    }

    override func setUp() async throws {
        try await super.setUp()
        AppDeviceKey.reset()
        _ = try AppDeviceKey.loadOrCreate()
    }

    override func tearDown() async throws {
        AppDeviceKey.reset()
        try await super.tearDown()
    }

    /// A split store the person opened, the app in front.
    private func start(autolock: Int = 0) async -> Run {
        let store = TieredStore(status: "locked", split: true)
        store.autolock = autolock
        let presence = FakePresence()
        presence.key = Data(repeating: 0x42, count: 32)
        let transport = FakeTransport()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            // one account, so the idle time and the main screen show
            switch "\(frame.module) \(frame.method)" {
            case "account list": return transport.answer(token, ["me@example.org"])
            case "account get": return transport.answer(token, ["jid": "me@example.org", "enabled": true])
            default: break
            }
            if let refusal = store.refusal(frame) {
                transport.fail(token, refusal)
            } else if let data = store.reply(frame) {
                transport.answer(token, data)
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport, presence: presence.keys)
        await env.bootstrap()
        _ = await env.unlockWithDevice()
        await env.handleScenePhase(.active)
        await settle()
        return Run(env: env, transport: transport, store: store)
    }

    private func step(_ run: Run, _ name: String, _ action: () async -> Void) async {
        run.transport.clear()
        await action()
        await settle()
        run.lines.append("> \(name)")
        run.lines += run.transport.sent.compactMap(Self.line)
        run.lines.append("= root \(run.env.rootState) gate \(run.env.pinGatePassed) store \(run.store.status)")
    }

    /// What changes something: the connections, the store's tiers, the idle time. Reads are left out,
    /// and of the store's requests only which keys went, never the keys.
    private static func line(_ frame: FakeTransport.SentFrame) -> String? {
        let args = frame.args.objectValue ?? [:]
        switch (frame.module, frame.method) {
        case ("conn", _), ("presence", "set_idle"):
            let words = args.keys.sorted().map { key in
                let value = word(args[key] ?? .null)
                // an instant of now differs at each run
                return "\(key)=\(key == "since" && value != "0" ? "now" : value)"
            }
            return ([frame.module, frame.method] + words).joined(separator: " ")

        case ("storage", "status"), ("storage", "info"):
            return nil

        case ("storage", _):
            return (["storage", frame.method] + args.keys.sorted()).joined(separator: " ")

        default:
            return nil
        }
    }

    private static func word(_ value: JSONValue) -> String {
        switch value {
        case .string(let text): text
        case .number(let number): String(Int(number))
        case .bool(let flag): String(flag)
        case .null: "nil"
        default: "…"
        }
    }

    private func check(_ run: Run, _ expected: [String], file: StaticString = #filePath, line: UInt = #line) {
        if let dump = ProcessInfo.processInfo.environment["LIFECYCLE_DUMP"] {
            let url = URL(fileURLWithPath: dump).appendingPathComponent("\(name).txt")
            try? run.lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(run.lines, expected, file: file, line: line)
    }

    // MARK: - iOS

    func testAwayAndBack() async {
        let run = await start()
        await step(run, "background") { await run.env.handleScenePhase(.background) }
        await step(run, "active") { await run.env.handleScenePhase(.active) }
        check(run, [
            "> background",
            "conn set_active active=0",
            "presence set_idle acc=me@example.org since=now",
            "conn suspend",
            "= root main gate true store unlocked",
            "> active",
            "conn resume",
            "conn set_active active=1",
            "presence set_idle acc=me@example.org since=0",
            "= root main gate true store unlocked"
        ])
    }

    func testAwayPastTheCloseDelay() async {
        let run = await start()
        await step(run, "background") { await run.env.handleScenePhase(.background) }
        await step(run, "close delay passes") { await run.env.closeMainWhileAway() }
        await step(run, "active") { await run.env.handleScenePhase(.active) }
        check(run, [
            "> background",
            "conn set_active active=0",
            "presence set_idle acc=me@example.org since=now",
            "conn suspend",
            "= root main gate true store unlocked",
            "> close delay passes",
            "storage close_main",
            "= root main gate true store call",
            "> active",
            "storage unlock mainKey",
            "conn pull acc=me@example.org event=State",
            "conn pull acc=me@example.org event=ConnError",
            "conn resume",
            "conn set_active active=1",
            "presence set_idle acc=me@example.org since=0",
            "= root main gate true store unlocked"
        ])
    }

    func testAwayPastTheAutolock() async {
        let run = await start(autolock: 1)
        await step(run, "background") { await run.env.handleScenePhase(.background) }
        await step(run, "autolock delay passes") { try? await Task.sleep(for: .milliseconds(1100)) }
        await step(run, "active") { await run.env.handleScenePhase(.active) }
        check(run, [
            "> background",
            "conn set_active active=0",
            "presence set_idle acc=me@example.org since=now",
            "conn suspend",
            "= root main gate true store unlocked",
            "> autolock delay passes",
            "= root main gate true store unlocked",
            "> active",
            "storage lock",
            "= root locked gate false store locked"
        ])
    }

    func testACallAnsweredOnALockedStore() async {
        let run = await start()
        await step(run, "background") { await run.env.handleScenePhase(.background) }
        await step(run, "lock now") { await run.env.lock() }
        await step(run, "answer") { _ = await run.env.unlockToAnswer() }
        await step(run, "active") { await run.env.handleScenePhase(.active) }
        check(run, [
            "> background",
            "conn set_active active=0",
            "presence set_idle acc=me@example.org since=now",
            "conn suspend",
            "= root main gate true store unlocked",
            "> lock now",
            "storage lock",
            "= root locked gate false store locked",
            "> answer",
            "storage unlock key",
            "conn resume",
            "conn network_changed",
            "= root locked gate false store call",
            "> active",
            "storage lock",
            "= root locked gate false store locked"
        ])
    }
}

// MARK: - The Mac

extension LifecycleFixtureTests {
    func testMacScreenLockAndUnlock() async {
        let run = await start()
        await step(run, "screen locked") { await run.env.handleMacPowerEvent(.screenLocked) }
        await step(run, "screen unlocked") { await run.env.handleMacPowerEvent(.screenUnlocked) }
        check(run, [
            "> screen locked",
            "conn set_active active=0",
            "presence set_idle acc=me@example.org since=now",
            "storage close_main",
            "= root main gate true store call",
            "> screen unlocked",
            "storage unlock mainKey",
            "conn pull acc=me@example.org event=State",
            "conn pull acc=me@example.org event=ConnError",
            "conn resume",
            "conn set_active active=1",
            "presence set_idle acc=me@example.org since=0",
            "= root main gate true store unlocked"
        ])
    }

    func testMacSleepAndWake() async {
        let run = await start()
        await step(run, "will sleep") { await run.env.handleMacPowerEvent(.willSleep) }
        await step(run, "did wake") { await run.env.handleMacPowerEvent(.didWake) }
        check(run, [
            "> will sleep",
            "conn set_active active=0",
            "presence set_idle acc=me@example.org since=now",
            "conn suspend",
            "storage close_main",
            "= root main gate true store call",
            "> did wake",
            "storage unlock mainKey",
            "conn pull acc=me@example.org event=State",
            "conn pull acc=me@example.org event=ConnError",
            "conn resume",
            "conn set_active active=1",
            "presence set_idle acc=me@example.org since=0",
            "conn network_changed",
            "= root main gate true store unlocked"
        ])
    }

    func testMacSleepWithTheScreenLocked() async {
        let run = await start()
        await step(run, "screen locked") { await run.env.handleMacPowerEvent(.screenLocked) }
        await step(run, "will sleep") { await run.env.handleMacPowerEvent(.willSleep) }
        await step(run, "did wake") { await run.env.handleMacPowerEvent(.didWake) }
        await step(run, "screen unlocked") { await run.env.handleMacPowerEvent(.screenUnlocked) }
        check(run, [
            "> screen locked",
            "conn set_active active=0",
            "presence set_idle acc=me@example.org since=now",
            "storage close_main",
            "= root main gate true store call",
            "> will sleep",
            "conn suspend",
            "= root main gate true store call",
            "> did wake",
            "conn resume",
            "conn network_changed",
            "= root main gate true store call",
            "> screen unlocked",
            "storage unlock mainKey",
            "conn pull acc=me@example.org event=State",
            "conn pull acc=me@example.org event=ConnError",
            "conn resume",
            "conn set_active active=1",
            "presence set_idle acc=me@example.org since=0",
            "= root main gate true store unlocked"
        ])
    }

    func testMacHiddenWindowThroughASleep() async {
        let run = await start()
        await step(run, "window hidden") { await run.env.applyMacScenePhase(.background) }
        await step(run, "will sleep") { await run.env.handleMacPowerEvent(.willSleep) }
        await step(run, "did wake") { await run.env.handleMacPowerEvent(.didWake) }
        await step(run, "window shown") { await run.env.applyMacScenePhase(.active) }
        check(run, [
            "> window hidden",
            "conn set_active active=0",
            "= root main gate true store unlocked",
            "> will sleep",
            "conn set_active active=0",
            "presence set_idle acc=me@example.org since=now",
            "conn suspend",
            "storage close_main",
            "= root main gate true store call",
            "> did wake",
            "storage unlock mainKey",
            "conn pull acc=me@example.org event=State",
            "conn pull acc=me@example.org event=ConnError",
            "conn resume",
            "conn set_active active=0",
            "presence set_idle acc=me@example.org since=0",
            "conn network_changed",
            "= root main gate true store unlocked",
            "> window shown",
            "conn resume",
            "conn set_active active=1",
            "= root main gate true store unlocked"
        ])
    }

    /// handover 9: another app in front, the screen locked past the auto-lock, unlocked, the app
    /// brought forward: it must show the lock screen.
    func testMacLockedPastTheAutolockWithTheWindowHidden() async {
        let run = await start(autolock: 1)
        await step(run, "window hidden") { await run.env.applyMacScenePhase(.background) }
        await step(run, "screen locked") { await run.env.handleMacPowerEvent(.screenLocked) }
        await step(run, "autolock delay passes") { try? await Task.sleep(for: .milliseconds(1100)) }
        await step(run, "screen unlocked") { await run.env.handleMacPowerEvent(.screenUnlocked) }
        await step(run, "window shown") { await run.env.applyMacScenePhase(.active) }
        check(run, [
            "> window hidden",
            "conn set_active active=0",
            "= root main gate true store unlocked",
            "> screen locked",
            "conn set_active active=0",
            "presence set_idle acc=me@example.org since=now",
            "storage close_main",
            "= root main gate true store call",
            "> autolock delay passes",
            "= root main gate true store call",
            "> screen unlocked",
            "storage unlock mainKey",
            "conn pull acc=me@example.org event=State",
            "conn pull acc=me@example.org event=ConnError",
            "conn resume",
            "conn set_active active=0",
            "presence set_idle acc=me@example.org since=0",
            "= root main gate true store unlocked",
            "> window shown",
            "storage lock",
            "= root locked gate false store locked"
        ])
    }
}
