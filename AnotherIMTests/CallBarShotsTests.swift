import SwiftUI
import XCTest
@testable import AnotherIM

/// A folded call's bar over the app moved down under it (`CallBarRoom`), drawn into PNGs, for the eye: two windows as
/// in the app, the call's with the bar and the app's under it showing a stand-in "New group" as a full-screen cover
/// and as a page sheet, in both themes, at a 6.9 inch phone's size with its 62 pt top safe area; and the cover on a
/// small phone's 20 pt status bar, its safe area made so on this simulator's (a page sheet's place cannot be). Only
/// with BAR_SHOTS_DIR set (TEST_RUNNER_BAR_SHOTS_DIR for xcodebuild).
@MainActor
final class CallBarShotsTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let contact = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private struct Phone {
        let name: String
        let size: CGSize
        let top: CGFloat
    }

    private let large = Phone(name: "440x956", size: CGSize(width: 440, height: 956), top: 62)
    private let small = Phone(name: "375x667", size: CGSize(width: 375, height: 667), top: 20)
    private let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["BAR_SHOTS_DIR"] ?? NSTemporaryDirectory())

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["BAR_SHOTS_DIR"], "no BAR_SHOTS_DIR")
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: path), withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["BAR_SHOTS_DIR"] == nil ? XCTestSuite(name: "CallBarShotsTests (off)") : super.defaultTestSuite
    }

    func testTheBarOverASheet() async throws {
        let (calls, transport) = try await makeModel()
        _ = await calls.startCall(to: contact, account: account)
        transport.emit("calls", "Active", ["acc": .string(account.rawValue), "sid": "tk-out"])
        await waitUntil { await MainActor.run { calls.call?.phase == .live } }
        calls.fold()
        for style in [UIUserInterfaceStyle.light, .dark] {
            let theme = style == .dark ? "dark" : "light"
            try shoot("bar-cover-\(theme)-\(large.name)", calls: calls, style: style, presentation: .fullScreen, phone: large)
            try shoot("bar-sheet-\(theme)-\(large.name)", calls: calls, style: style, presentation: .pageSheet, phone: large)
            try shoot("bar-cover-\(theme)-\(small.name)", calls: calls, style: style, presentation: .fullScreen, phone: small)
        }
    }

    private func shoot(_ name: String, calls: CallsModel, style: UIUserInterfaceStyle, presentation: UIModalPresentationStyle, phone: Phone) throws {
        let size = phone.size
        let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let room = CallWindowRoom()
        let barHost = UIHostingController(rootView: CallMinimisedBar(screen: calls.screen, room: room)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
        barHost.view.backgroundColor = .clear
        let callWindow = window(barHost, frame: CGRect(origin: .zero, size: size), scene: windowScene, style: style)
        callWindow.windowLevel = .normal + 1
        // the phone's status area in place of this simulator's, for the bar and the app's controllers alike
        let fake = phone.top - callWindow.safeAreaInsets.top
        barHost.additionalSafeAreaInsets.top = fake
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let bar = try XCTUnwrap(room.bar, name)
        XCTAssertEqual(bar.minY, 0, "\(name): up under the status area")
        XCTAssertGreaterThanOrEqual(bar.height, SharedStyle.Size.hitTarget, name)
        XCTAssertGreaterThan(bar.maxY, phone.top, "\(name): words below the status area")
        print("bar \(name): \(bar.height) high, \(bar.maxY - phone.top) below the status area")

        let appRoot = UIHostingController(rootView: SharedStyle.Colors.Background.light.ignoresSafeArea())
        appRoot.additionalSafeAreaInsets.top = fake
        let appFrame = CallBarRoom.appWindow(scene: callWindow.frame, bar: bar, statusArea: phone.top, movesWindow: true)
        let appWindow = window(appRoot, frame: appFrame, scene: windowScene, style: style)
        let sheet = UIHostingController(rootView: Self.newGroup)
        sheet.additionalSafeAreaInsets.top = fake
        sheet.modalPresentationStyle = presentation
        appRoot.present(sheet, animated: false)
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        defer {
            appRoot.dismiss(animated: false)
            appWindow.isHidden = true
            callWindow.isHidden = true
        }
        XCTAssertEqual(appWindow.frame.minY + appRoot.view.safeAreaInsets.top, bar.maxY, accuracy: 0.01, name)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            appWindow.drawHierarchy(in: appWindow.frame, afterScreenUpdates: true)
            callWindow.drawHierarchy(in: callWindow.frame, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }

    private func window(_ root: UIViewController, frame: CGRect, scene: UIWindowScene?, style: UIUserInterfaceStyle) -> UIWindow {
        let window = UIWindow(frame: frame)
        window.windowScene = scene
        window.frame = frame
        window.overrideUserInterfaceStyle = style
        root.overrideUserInterfaceStyle = style
        window.rootViewController = root
        window.isHidden = false
        return window
    }

    /// the owner's screen in its place: a "New group" with Cancel and Skip over a form
    private static var newGroup: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(text: .constant("")) { Text(verbatim: "Group name") }
                }
                Section {
                    ForEach(["Ann", "Bob", "Cleo"], id: \.self) { Text(verbatim: $0) }
                }
            }
            .navigationTitle(Text(verbatim: "New group"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(action: {}, label: { Text(verbatim: "Cancel") }) }
                ToolbarItem(placement: .confirmationAction) { Button(action: {}, label: { Text(verbatim: "Skip") }) }
            }
        }
    }

    private func makeModel() async throws -> (CallsModel, FakeTransport) {
        let (runtime, transport) = try await makeRuntime()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("callers.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            transport.answer(token, frame.module == "calls" && frame.method == "start" ? "tk-out" : "")
        }
        let model = CallsModel(runtime: runtime, logger: AppLogger(), callKit: FakeCallKit(), callersURL: url)
        model.microphonePermission = { true }
        model.setScreenAwake = { _ in }
        model.setProximityMonitored = { _ in }
        model.setSpeakerOverride = { _ in true }
        await model.start()
        addTeardownBlock { await model.stop() }
        return (model, transport)
    }
}
