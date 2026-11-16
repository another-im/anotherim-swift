import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The sign-in's screens drawn into PNGs, for the eye: a Mac-sized window
/// (regular width) and a phone. Only with SIGNIN_SHOTS_DIR set
/// (TEST_RUNNER_SIGNIN_SHOTS_DIR for xcodebuild); a simulator launched with
/// `MacMeasure` in its defaults draws the Mac's measure.
@MainActor
final class SignInShotsTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        let path = try XCTUnwrap(
            ProcessInfo.processInfo.environment["SIGNIN_SHOTS_DIR"],
            "no SIGNIN_SHOTS_DIR"
        )
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override class var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["SIGNIN_SHOTS_DIR"] == nil ? XCTestSuite(name: "SignInShotsTests (off)") : super.defaultTestSuite
    }

    func testTheMenu() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let model = SignInModel(env: env, context: .welcome, brokerConfigured: true)
        try shoot("menu-wide", env: env, wide: true) { SignInScreen(model: model) }
        try shoot("menu-phone", env: env, wide: false) { SignInScreen(model: SignInModel(env: env, context: .welcome, brokerConfigured: true)) }
    }

    func testThePassword() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let model = SignInModel(env: env, context: .welcome, brokerConfigured: true)
        model.passwordMode = true
        model.address = "ann"
        try shoot("password-wide", env: env, wide: true) { SignInScreen(model: model) }
    }

    func testTheSheet() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let model = SignInModel(env: env, context: .addAccount, brokerConfigured: true)
        try shoot("sheet-wide", env: env, wide: true) { SignInScreen(model: model) }
    }

    func testTheProvider() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let model = SignInModel(env: env, context: .welcome)
        try shoot("provider-wide", env: env, wide: true) { SignInProviderScreen(model: model) }
    }

    func testTheOrganisation() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        try shoot("sso-wide", env: env, wide: true) { SsoSignInScreen(env: env, onCompleted: { _ in }) }
    }

    private func shoot(_ name: String, env: AppEnvironment, wide: Bool, @ViewBuilder _ screen: @escaping () -> some View) throws {
        let size = wide ? CGSize(width: 1080, height: 740) : CGSize(width: 393, height: 852)
        let root = RouterView { _ in screen() }
            .environmentObject(env)
            .dynamicTypeSize(wide ? .xSmall : .large)
            .modifier(MacIdiomControls())
        let host = UIHostingController(rootView: root)
        host.overrideUserInterfaceStyle = .dark
        host.traitOverrides.horizontalSizeClass = wide ? .regular : .compact
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = host
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }
}
