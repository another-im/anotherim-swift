@testable import AnotherIM
import UIKit
import XCTest

/// The text size setting: its steps, where it is kept, and the platform's
/// proportion it scales.
@MainActor
final class TextScaleTests: XCTestCase {
    func testAStepIsTheNearestOffered() {
        XCTAssertEqual(TextScale.clamped(1), 1)
        XCTAssertEqual(TextScale.clamped(1.17), 1.2)
        XCTAssertEqual(TextScale.clamped(0.1), TextScale.steps.first)
        XCTAssertEqual(TextScale.clamped(9), TextScale.steps.last)
        XCTAssertTrue(TextScale.steps.contains(TextScale.defaultStep))
    }

    func testTheSizeIsKeptWithTheInterfaceSettings() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TextScaleTests"))
        defaults.removePersistentDomain(forName: "TextScaleTests")
        var settings = AppInterfaceSettings.load(from: defaults)
        XCTAssertEqual(settings.textSize, TextScale.defaultStep, "the platform's own size at first")

        settings.textSize = 1.35
        settings.save(to: defaults)
        XCTAssertEqual(AppInterfaceSettings.load(from: defaults).textSize, 1.35)

        // A size stored by hand off the steps comes back on one.
        defaults.set(1.3, forKey: TextScale.defaultsKey)
        XCTAssertEqual(AppInterfaceSettings.load(from: defaults).textSize, 1.35)

        // As a launch argument gives it (`-AppTextSize 1.2`), a string.
        defaults.set("1.2", forKey: TextScale.defaultsKey)
        XCTAssertEqual(TextScale.stored(in: defaults), 1.2)
        defaults.removePersistentDomain(forName: "TextScaleTests")
    }

    /// A step is as many Dynamic Type sizes over or under the system's,
    /// kept within the system's range.
    func testAStepMovesTheSystemsSize() {
        XCTAssertEqual(TextScale.category(.large, movedBy: 1), .large)
        XCTAssertEqual(TextScale.category(.large, movedBy: 0.8), .small)
        XCTAssertEqual(TextScale.category(.large, movedBy: 1.5), .accessibilityMedium)
        XCTAssertEqual(TextScale.category(.extraSmall, movedBy: 0.8), .extraSmall)
        XCTAssertEqual(TextScale.category(.accessibilityExtraExtraExtraLarge, movedBy: 1.5), .accessibilityExtraExtraExtraLarge)
    }

    /// The Mac's type at its default: a message 15pt, a caption 11, a
    /// time 10.5, between and past the sizes named in proportion.
    func testTheMacsSizes() {
        XCTAssertEqual(MacType.size(.callout), 15)
        XCTAssertEqual(MacType.size(.caption), 11)
        XCTAssertEqual(MacType.size(.caption2), 10.5)
        XCTAssertEqual(MacType.size(.body), 15.5, accuracy: 0.001)
        XCTAssertEqual(MacType.size(.largeTitle), 28)
        XCTAssertEqual(MacType.size(4), 4, accuracy: 0.001)
        XCTAssertEqual(MacType.size(68), 56, accuracy: 0.001)
    }

    func testAStepRedrawsTheTypeAndTheElements() {
        let scale = TextScale.shared
        let before = scale.step
        defer { scale.setStep(before) }

        scale.setStep(1)
        let atDefault = SharedStyle.Fonts.composerUIFont.pointSize
        XCTAssertEqual(SharedStyle.Fonts.element(24), 24, "elements keep their size at the default")

        scale.setStep(1.5)
        XCTAssertEqual(SharedStyle.Fonts.element(24), 36)
        XCTAssertGreaterThan(SharedStyle.Fonts.composerUIFont.pointSize, atDefault)
    }
}
