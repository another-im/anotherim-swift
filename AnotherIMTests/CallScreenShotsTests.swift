import SwiftUI
import XCTest
@testable import AnotherIM

/// The call's screen drawn into PNGs, for the eye, from a call set by hand on the calls' own `CallScreenModel` and
/// hosted as the call's window hosts it (`CallLayer`), with stand-in pictures for the videos: black, white or busy.
/// What that host cannot be told (the chrome hidden, the security card open, a text size of the test's own, a call
/// ringing in the system's banner) is the screen alone. Each state in both themes, over the three pictures where video shows, with the
/// chrome shown and hidden, at a small phone's, a 6.9 inch phone's, an iPad's and a Mac window's size, and at an
/// accessibility text size. Only with CALL_SCREEN_SHOTS_DIR set (TEST_RUNNER_CALL_SCREEN_SHOTS_DIR for
/// xcodebuild).
@MainActor
final class CallScreenShotsTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let contact = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let longContact = try! BareJID("alexandra.konstantinopolskaya-vasilieva@conference.example.org") // swiftlint:disable:this force_try
    private let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CALL_SCREEN_SHOTS_DIR"] ?? NSTemporaryDirectory())

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["CALL_SCREEN_SHOTS_DIR"], "no CALL_SCREEN_SHOTS_DIR")
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: path), withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["CALL_SCREEN_SHOTS_DIR"] == nil ? XCTestSuite(name: "CallScreenShotsTests (off)") : super.defaultTestSuite
    }

    private enum Picture: String, CaseIterable {
        case black
        case white
        case busy
    }

    private struct Device {
        let name: String
        let size: CGSize
        let safeArea: UIEdgeInsets
    }

    private let large = Device(name: "440x956", size: CGSize(width: 440, height: 956), safeArea: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0))
    private let small = Device(name: "375x667", size: CGSize(width: 375, height: 667), safeArea: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0))
    private let pad = Device(name: "1032x1376", size: CGSize(width: 1032, height: 1376), safeArea: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0))
    private let mac = Device(name: "1000x700", size: CGSize(width: 1000, height: 700), safeArea: UIEdgeInsets(top: 28, left: 0, bottom: 0, right: 0))

    func testTheScreen() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let avatars = env.avatars
        let calls = try XCTUnwrap(env.calls)
        calls.setScreenAwake = { _ in }
        calls.setProximityMonitored = { _ in }
        for style in [UIUserInterfaceStyle.light, .dark] {
            let theme = style == .dark ? "dark" : "light"
            func shoot(
                _ name: String, _ call: CallSnapshot, stage: CallStage = CallStage(), picture: Picture = .busy, mineLarge: Bool = false,
                device: Device? = nil, type: DynamicTypeSize? = nil, controls: Bool = true, security: Bool = false
            ) throws {
                let device = device ?? large
                calls.screen.call = call
                calls.screen.stage = stage
                calls.screen.video = Self.videos(picture, mineLarge: mineLarge)
                let hosted = type == nil && controls && !security && CallRules.surface(call, stage: stage) != .none
                let screen = hosted
                    ? AnyView(CallLayer(env: env, calls: calls, room: CallWindowRoom()))
                    : AnyView(CallScreen(model: calls.screen, avatars: avatars, controlsVisible: controls, securityExpanded: security))
                let suffix = type.map { $0 == .accessibility5 ? "-ax5" : "-xxxl" } ?? ""
                try self.shoot("\(name)\(suffix)-\(theme)-\(device.name)", screen, avatars: avatars, style: style, device: device, type: type)
            }

            try shoot("connecting", call(.connecting))
            try shoot("bar", call(), stage: CallStage(fold: .bar))
            try shoot("bar-video", both(), stage: CallStage(fold: .bar))
            for device in [large, small, pad, mac] {
                try shoot("voice", call(), device: device)
            }
            for device in [large, small, pad, mac] {
                try shoot("voice-named", named(call()), device: device)
                try shoot("both-busy-named", named(both()), device: device)
            }
            try shoot("voice-named", named(call()), type: .accessibility5)
            try shoot("both-busy-named", named(both()), type: .accessibility5)
            try shoot("both-busy-named-long", named(both(peer: longContact)), device: small)
            try shoot("both-white-named", named(both()), picture: .white)
            try shoot("bar-named", named(call()), stage: CallStage(fold: .bar))
            try shoot("voice", call(), type: .accessibility5)
            try shoot("voice-long", call(peer: longContact))
            try shoot("voice-security", call(), security: true)
            var pending = call()
            pending.camera = .pending
            try shoot("camera-pending", pending)
            for picture in Picture.allCases {
                try shoot("ours-\(picture.rawValue)", mine(call()), picture: picture, mineLarge: true)
                try shoot("peers-\(picture.rawValue)", peers(call()), picture: picture)
                for device in [large, small] {
                    try shoot("both-\(picture.rawValue)", both(), picture: picture, device: device)
                }
                for device in [large, small] {
                    try shoot("both-\(picture.rawValue)-hidden", both(), picture: picture, device: device, controls: false)
                }
            }
            try shoot("both-busy", both(), device: pad)
            try shoot("both-busy", both(), device: mac)
            try shoot("both-busy", both(), type: .accessibility5)
            try shoot("both-white", both(), picture: .white, type: .accessibility5)
            try shoot("both-busy", both(), device: small, type: .accessibility5)
            try shoot("both-busy-long", both(peer: longContact))
            for device in [large, small] {
                try shoot("both-busy-long", both(peer: longContact), device: device, type: .accessibility5)
                try shoot("both-busy-long", both(peer: longContact), device: device, type: .xxxLarge)
            }
            try shoot("both-busy-security", both(), security: true)
            try shoot("both-busy-swapped", both(), stage: CallStage(isSelfViewLarge: true))
            try shoot("both-busy-topleading", both(), stage: CallStage(tileCorner: .topLeading))
            var paused = mine(call())
            paused.peerMedia = CallPeerMedia(sendsVideo: true, videoMuted: true)
            try shoot("peer-paused", paused, picture: .white, mineLarge: true)
            var held = call()
            held.peerMedia.held = true
            try shoot("peer-held", held)
            var muted = both()
            muted.peerMedia.audioMuted = true
            muted.isMuted = true
            muted.route = .speaker
            try shoot("peer-muted", muted, picture: .white)
            for refusal in [CallCameraRefusal.permission, .unavailable, .peer] {
                var refused = call()
                refused.camera = .refused(refusal)
                refused.notice = refusal.notice(name: refused.name, device: .iPhone)
                try shoot("refused-\(refusal)", refused)
            }
            var refusedOverVideo = peers(call())
            refusedOverVideo.camera = .refused(.busy)
            refusedOverVideo.notice = CallCameraRefusal.busy.notice(name: refusedOverVideo.name)
            try shoot("refused-busy-video", refusedOverVideo, picture: .white)
            var gateway = call()
            gateway.noVideoThrough = .telegram
            gateway.notice = CallCameraRefusal.gateway(.telegram).notice(name: gateway.name)
            try shoot("refused-gateway", gateway)
            try shoot("refused-gateway", gateway, device: mac)
            var peerRefused = call()
            peerRefused.camera = .refused(.peer)
            peerRefused.notice = CallCameraRefusal.peer.notice(name: peerRefused.name)
            try shoot("refused-peer", peerRefused, device: mac)
            var notice = peers(call())
            notice.notice = "Ann's connection is weak"
            notice.route = .headset
            try shoot("notice", notice, picture: .black)
            var warning = call()
            warning.warning = "The call goes through a relay"
            try shoot("voice-warning", warning)
            var ringing = call(.ringingIn, direction: .incoming)
            ringing.isKnownToCallKit = true
            try shoot("ringing-in", ringing)
            try shoot("ended-declined", call(.ended(CallEnd(outcome: .declined, reason: "", failed: false, at: Date()))))
            try shoot("ended-failed", call(.ended(CallEnd(outcome: .failed, reason: "no media path to the peer", failed: true, at: Date()))))
            try shoot("ended-failed", call(.ended(CallEnd(outcome: .failed, reason: "no media path to the peer", failed: true, at: Date()))), type: .accessibility5)
        }
    }

    // MARK: - Calls

    /// live for a minute and a half, the emoji compared
    private func call(_ phase: CallPhase = .live, direction: CallDirection = .outgoing, peer: BareJID? = nil) -> CallSnapshot {
        let peer = peer ?? contact
        var call = CallSnapshot(id: "tk-1", callKitID: UUID(), account: account, peer: peer, name: peer.rawValue, direction: direction, phase: phase)
        if phase == .live {
            call.connectedAt = Date().addingTimeInterval(-83)
        }
        call.security = CallSecurity(encryption: "omemo", trust: "trusted", sas: ["💡", "☂️", "✈️", "🍌", "🎩", "🌷", "🍄"].map { CallSASEmoji(emoji: $0, name: "") })
        return call
    }

    private func named(_ call: CallSnapshot) -> CallSnapshot {
        var call = call
        call.name = "Ann Lee"
        return call
    }

    private func mine(_ call: CallSnapshot) -> CallSnapshot {
        var call = call
        call.camera = .on
        call.isSelfViewRendering = true
        call.route = .speaker
        return call
    }

    private func peers(_ call: CallSnapshot) -> CallSnapshot {
        var call = call
        call.peerMedia.sendsVideo = true
        call.isPeerVideoRendering = true
        return call
    }

    private func both(peer: BareJID? = nil) -> CallSnapshot {
        mine(peers(call(peer: peer)))
    }

    // MARK: - Stand-in pictures

    /// the peer's camera the picture, ours a grey gradient; or ours the picture where it is the large one alone
    private static func videos(_ picture: Picture, mineLarge: Bool) -> CallVideoViews {
        CallVideoViews(
            peer: { AnyView(remote(picture)) },
            mine: { _ in mineLarge ? AnyView(remote(picture)) : AnyView(selfView) }
        )
    }

    @ViewBuilder
    private static func remote(_ picture: Picture) -> some View {
        switch picture {
        case .black:
            Color.black

        case .white:
            Color.white

        case .busy:
            busy
        }
    }

    /// a photo's light and dark: a bright sky over a dark room, a lamp, light stripes and a dark figure
    private static var busy: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.92), Color(red: 0.55, green: 0.45, blue: 0.38), Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
            HStack(spacing: 18) {
                ForEach(0..<8, id: \.self) { index in
                    Rectangle()
                        .fill(index.isMultiple(of: 2) ? Color(red: 0.85, green: 0.75, blue: 0.62) : Color(white: 0.15))
                        .frame(width: 22)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.bottom, 300)
            Circle()
                .fill(Color.white)
                .frame(width: 90)
                .offset(x: 110, y: -330)
            Ellipse()
                .fill(Color(white: 0.05))
                .frame(width: 320, height: 520)
                .offset(x: -40, y: 180)
            Circle()
                .fill(Color(red: 0.9, green: 0.72, blue: 0.62))
                .frame(width: 180)
                .offset(x: 60, y: -40)
        }
        .clipped()
    }

    private static var selfView: some View {
        LinearGradient(colors: [Color(white: 0.7), Color(white: 0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                Circle()
                    .fill(Color(white: 0.55))
                    .frame(width: 60)
            }
    }

    // MARK: - Drawing

    private func shoot(_ name: String, _ view: some View, avatars: AvatarService, style: UIUserInterfaceStyle, device: Device, type: DynamicTypeSize?) throws {
        // a phone's width compact on any simulator, as a phone has it
        let root = view
            .dynamicTypeSize(type ?? .large)
            .environment(\.horizontalSizeClass, device.size.width < MainScreen.wideWidth ? .compact : .regular)
            .environmentObject(avatars)
        let host = UIHostingController(rootView: root)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(origin: .zero, size: device.size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        // the device's safe area in place of the test host's
        let has = window.safeAreaInsets
        let wants = device.safeArea
        host.additionalSafeAreaInsets = UIEdgeInsets(top: wants.top - has.top, left: wants.left - has.left, bottom: wants.bottom - has.bottom, right: wants.right - has.right)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        defer { window.isHidden = true }
        XCTAssertEqual(host.view.safeAreaInsets, device.safeArea, name)
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }
}
