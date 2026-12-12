import AVFoundation
import SwiftUI
import UIKit

// MARK: - The URI

/// XEP-0147 with two query types of interest (`DeviceLink::classify`):
/// `xmpp:…?login` is a sign-in code, `xmpp:…?roster;preauth=…` an
/// invitation (XEP-0379). `xmpp://authority/path` names the account to act
/// from before the target; a device with no account has none, so the
/// authority is skipped rather than mistaken for the JID.
enum DeviceLinkURI {
    enum Kind: Equatable, Sendable {
        case login
        case invitation
        case other
    }

    static func classify(_ uri: String) -> Kind {
        var rest = Substring(uri.trimmingCharacters(in: .whitespacesAndNewlines))
        guard rest.lowercased().hasPrefix("xmpp:") else { return .other }
        rest = rest.dropFirst(5)
        if rest.hasPrefix("//") {
            let afterAuthority = rest.dropFirst(2)
            guard let slash = afterAuthority.firstIndex(of: "/") else { return .other }
            rest = afterAuthority[afterAuthority.index(after: slash)...]
        }
        guard let question = rest.firstIndex(of: "?") else { return .other }
        var query = rest[rest.index(after: question)...]
        if let hash = query.firstIndex(of: "#") {
            query = query[..<hash]
        }
        let typePart = query.firstIndex(of: ";").map { query[..<$0] } ?? query
        let type = (String(typePart).removingPercentEncoding ?? String(typePart)).lowercased()
        if type == "login" { return .login }
        if type == "roster", query.lowercased().contains(";preauth=") { return .invitation }
        return .other
    }
}

// MARK: - The model

@MainActor
final class DeviceLinkScanModel: ObservableObject {
    enum Camera: Equatable {
        case asking
        case authorized
        case denied
        case unavailable
    }

    @Published private(set) var camera: Camera = .asking
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    /// Something to say that is not a failure: an invitation, say.
    @Published private(set) var notice: String?
    @Published private(set) var signedIn: BareJID?

    let session = QRScannerSession()
    private let env: AppEnvironment
    private var task: Task<Void, Never>?
    private var lastRefused: String?

    init(env: AppEnvironment) {
        self.env = env
    }

    deinit {
        task?.cancel()
        session.stop()
    }

    func requestCamera() async {
        guard camera == .asking else { return }
        guard AVCaptureDevice.default(for: .video) != nil else {
            camera = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            camera = .authorized

        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            camera = granted ? .authorized : .denied

        case .denied, .restricted:
            camera = .denied

        @unknown default:
            camera = .denied
        }
        if camera == .authorized {
            session.start()
        }
    }

    func stop() {
        session.stop()
    }

    /// A code the camera read. The same refused text is not reported again
    /// while it stays in view.
    func scanned(_ text: String) {
        guard !busy else { return }
        if text == lastRefused { return }
        submit(text)
    }

    func submit(_ text: String) {
        let uri = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uri.isEmpty, !busy else { return }
        error = nil
        notice = nil
        switch DeviceLinkURI.classify(uri) {
        case .login:
            signIn(uri)

        case .invitation:
            lastRefused = uri
            // Before any account the invitation waits in the link inbox and
            // opens once one is signed in (XMPPLinkPresenter), said here
            // rather than again by the welcome. Adding a second account, it
            // belongs in Invite a contact, which accepts it.
            if env.rootState == .main {
                notice = String(
                    localized: "DeviceLinkScan.invitationElsewhere",
                    defaultValue: "That is an invitation to a contact, not a sign-in code. Paste it under Invite a contact, in Contacts."
                )
            } else {
                env.links.receive(text: uri, quiet: true)
                notice = String(
                    localized: "DeviceLinkScan.invitationKept",
                    defaultValue: "That is an invitation to a contact, not a sign-in code. It opens once you are signed in."
                )
            }

        case .other:
            lastRefused = uri
            error = String(localized: "DeviceLinkScan.notACode", defaultValue: "That is not a sign-in code.")
        }
    }

    private func signIn(_ uri: String) {
        busy = true
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let jid = try await self.env.loginFromUri(uri)
                self.busy = false
                self.session.stop()
                self.signedIn = jid
            } catch {
                self.busy = false
                self.lastRefused = uri
                self.error = error.localizedDescription
            }
        }
    }
}
