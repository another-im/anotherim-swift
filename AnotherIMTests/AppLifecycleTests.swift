import XCTest
@testable import AnotherIM

/// The lifecycle's decisions alone, without a backend: what each turn asks for, and what it leaves out.
final class AppLifecycleTests: XCTestCase {
    func testThePhonesAwayAndReturn() {
        var life = AppLifecycle()
        XCTAssertEqual(life.step(.background), [.foreground(false), .startAutolockCount, .scheduleAwayClose, .relockAfterWake, .leaveScreen, .suspend])
        XCTAssertFalse(life.isForeground)
        XCTAssertEqual(life.step(.active), [.foreground(true), .comeBack(onScreen: true)])
        XCTAssertTrue(life.isForeground)
    }

    func testAHiddenMacWindowIsNotAway() {
        var life = AppLifecycle()
        _ = life.step(.active)
        XCTAssertEqual(life.step(.windowHidden), [.startAutolockCount, .notOnScreen])
        XCTAssertTrue(life.isForeground, "connected, its messages open, its calls ringing")
    }

    func testAWindowShownOnALockedMacWaitsForTheUnlock() {
        var life = AppLifecycle()
        _ = life.step(.windowHidden)
        _ = life.step(.screenLocked)
        XCTAssertEqual(life.step(.windowShown), [])
        XCTAssertEqual(life.step(.screenUnlocked), [.foreground(true), .comeBack(onScreen: true)])
    }

    func testTheSameMacEventTwiceIsOnce() {
        var life = AppLifecycle()
        XCTAssertFalse(life.step(.screenLocked).isEmpty)
        XCTAssertEqual(life.step(.screenLocked), [])
        XCTAssertFalse(life.step(.willSleep).isEmpty)
        XCTAssertEqual(life.step(.willSleep), [])
        XCTAssertEqual(life.step(.screenUnlocked), [], "asleep still: the wake brings the app back")
    }

    func testASleepWithTheScreenLockedIsNotIdleAgain() {
        var life = AppLifecycle()
        _ = life.step(.screenLocked)
        XCTAssertEqual(life.step(.willSleep), [.foreground(false), .startAutolockCount, .suspend, .closeMain])
        XCTAssertEqual(life.step(.didWake), [.foreground(true), .bringAccountsUp], "the messages wait for the unlock")
    }

    func testAWakeWithTheWindowHiddenComesBackOffScreen() {
        var life = AppLifecycle()
        _ = life.step(.windowHidden)
        _ = life.step(.willSleep)
        XCTAssertEqual(life.step(.didWake), [.foreground(true), .comeBack(onScreen: false), .networkChanged])
    }
}
