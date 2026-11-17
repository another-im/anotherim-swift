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

    /// The iPhone keeps today's type; an iPad draws the Mac's sizes, at
    /// the factor of 1 the Mac has at its default text size.
    func testThePlatformsProportion() {
        XCTAssertEqual(TextScale.platformFactor, 1)
        XCTAssertEqual(TextScale.usesMacType, UIDevice.current.userInterfaceIdiom == .pad || SharedStyle.isMac)
    }

    /// The Mac's type at its default: a message 15pt, a preview 13, a time
    /// 11, between and past the sizes named in proportion.
    func testTheMacsSizes() {
        XCTAssertEqual(MacType.size(16), 15)
        XCTAssertEqual(MacType.size(14), 13)
        XCTAssertEqual(MacType.size(12), 11)
        XCTAssertEqual(MacType.size(17), 15.5, accuracy: 0.001)
        XCTAssertEqual(MacType.size(4), 4, accuracy: 0.001)
        XCTAssertEqual(MacType.size(68), 56, accuracy: 0.001)
        let set = SharedStyle.FontSet(factor: 1.2, followsDynamicType: false, macType: true)
        XCTAssertEqual(set.size(16), 18, accuracy: 0.001)
        XCTAssertEqual(set.body1UIFont.pointSize, 16 * 1.2, accuracy: 0.01)
        XCTAssertEqual(SharedStyle.FontSet(factor: 1, followsDynamicType: false).size(16), 16)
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
        let atDefault = SharedStyle.FontSet(factor: factor, followsDynamicType: TextScale.followsDynamicType, macType: TextScale.usesMacType)
        XCTAssertEqual(scale.fonts.body1UIFont.pointSize, atDefault.body1UIFont.pointSize * 1.5, accuracy: 0.5)
    }
}
