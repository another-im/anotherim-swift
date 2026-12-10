import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// Screens drawn into PNGs for the eye, from fake data, light and dark. Only with UI_SHOTS_DIR set
/// (TEST_RUNNER_UI_SHOTS_DIR for xcodebuild); UI_SHOTS_SUFFIX names a run (a text size set on the simulator).
@MainActor
enum UIShots {
    static let phone = CGSize(width: 393, height: 852)

    static var isOn: Bool { ProcessInfo.processInfo.environment["UI_SHOTS_DIR"] != nil }

    /// wait, on the main actor, until the fake server's answers are in
    static func until(_ condition: () -> Bool) async {
        for _ in 0 ..< 2000 where !condition() {
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertTrue(condition(), "the condition did not hold in time")
    }

    /// `name` is "area/screen": the area is a folder under the shots directory
    static func shoot(_ name: String, env: AppEnvironment, size: CGSize = phone, @ViewBuilder _ screen: @escaping () -> some View) async throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["UI_SHOTS_DIR"], "no UI_SHOTS_DIR")
        let suffix = ProcessInfo.processInfo.environment["UI_SHOTS_SUFFIX"].map { "-" + $0 } ?? ""
        let file = URL(fileURLWithPath: path).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        for style in [UIUserInterfaceStyle.light, .dark] {
            let root = RouterView { _ in screen() }
                .environmentObject(env)
                .environmentObject(env.avatars)
                .modifier(TextScaleBody())
            let host = UIHostingController(rootView: root)
            host.overrideUserInterfaceStyle = style
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            window.overrideUserInterfaceStyle = style
            window.rootViewController = host
            window.makeKeyAndVisible()
            // a sleep, not a nested run loop: the screen's own tasks run meanwhile
            try await Task.sleep(for: .milliseconds(1500))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            window.isHidden = true
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: file.path + "-\(style == .dark ? "dark" : "light")\(suffix).png"))
        }
    }
}
