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

    /// The iPhone keeps today's type; an iPad's starts at the Mac's proportion.
    func testThePlatformsProportion() {
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertEqual(TextScale.platformFactor, 13.0 / 17.0, accuracy: 0.001)
        } else {
            XCTAssertEqual(TextScale.platformFactor, 1)
        }
    }

    func testAStepRedrawsTheTypeAndTheElements() {
        let scale = TextScale.shared
        let before = scale.step
        defer { scale.setStep(before) }

        scale.setStep(1)
        let factor = scale.factor
        XCTAssertEqual(SharedStyle.Fonts.element(24), 24, "elements keep their size at the default")

        scale.setStep(1.5)
        XCTAssertEqual(scale.factor, factor * 1.5, accuracy: 0.0001)
        XCTAssertEqual(SharedStyle.Fonts.element(24), 36)
        let atDefault = SharedStyle.FontSet(factor: factor, followsDynamicType: TextScale.followsDynamicType)
        XCTAssertEqual(scale.fonts.body1UIFont.pointSize, atDefault.body1UIFont.pointSize * 1.5, accuracy: 0.5)
    }
}
