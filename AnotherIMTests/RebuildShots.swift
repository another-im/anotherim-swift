import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// Draws a screen into PNGs for the eye: light, dark and one at XXXL. Only with REBUILD_SHOTS_DIR set
/// (TEST_RUNNER_REBUILD_SHOTS_DIR for xcodebuild); the area's folder is made under it.
@MainActor
class RebuildShotsCase: XCTestCase {
    var area: String { "" }
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["REBUILD_SHOTS_DIR"], "no REBUILD_SHOTS_DIR")
        dir = URL(fileURLWithPath: path).appendingPathComponent(area)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override class var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["REBUILD_SHOTS_DIR"] == nil ? XCTestSuite(name: "\(self) (off)") : super.defaultTestSuite
    }

    /// light and dark, and XXXL in light when `large`
    func shootAll(_ name: String, env: AppEnvironment, large: Bool = true, height: CGFloat = 852, settle: TimeInterval = 1.5, @ViewBuilder _ screen: @escaping () -> some View) throws {
        try shoot("\(name)-light", env: env, style: .light, height: height, settle: settle, screen)
        try shoot("\(name)-dark", env: env, style: .dark, height: height, settle: settle, screen)
        if large {
            try shoot("\(name)-xxxl", env: env, style: .light, size: .xxxLarge, height: height, settle: settle, screen)
        }
    }

    func shoot(
        _ name: String,
        env: AppEnvironment,
        style: UIUserInterfaceStyle,
        size: DynamicTypeSize? = nil,
        height: CGFloat = 852,
        settle: TimeInterval = 1.5,
        @ViewBuilder _ screen: @escaping () -> some View
    ) throws {
        let root = RouterView { _ in
            screen()
                .modifier(OptionalTypeSize(size: size))
        }
        .environmentObject(env)
        .environmentObject(env.avatars)
        .modifier(TextScaleBody())
        let host = UIHostingController(rootView: root)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: height))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }
}

private struct OptionalTypeSize: ViewModifier {
    let size: DynamicTypeSize?

    func body(content: Content) -> some View {
        if let size {
            content.dynamicTypeSize(size)
        } else {
            content
        }
    }
}
