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

// MARK: - The camera

/// An `AVCaptureSession` with a metadata output for QR codes, driven off the
/// main thread; the codes come back on the main queue.
final class QRScannerSession: @unchecked Sendable {
    let session = AVCaptureSession()
    let output = AVCaptureMetadataOutput()

    private let queue = DispatchQueue(label: "im.another.device-link-scanner")
    private var configured = false

    func start() {
        queue.async { [self] in
            configureIfNeeded()
            guard configured, !session.isRunning else { return }
            session.startRunning()
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    private func configureIfNeeded() {
        guard !configured else { return }
        session.beginConfiguration()
        defer {
            session.commitConfiguration()
        }
        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input),
            session.canAddOutput(output)
        else {
            return
        }
        session.addInput(input)
        session.addOutput(output)
        if output.availableMetadataObjectTypes.contains(.qr) {
            output.metadataObjectTypes = [.qr]
        }
        configured = true
    }
}

struct QRScannerView: UIViewRepresentable {
    let session: QRScannerSession
    let isPaused: Bool
    let onCode: @MainActor (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode)
    }

    func makeUIView(context: Context) -> QRScannerPreviewView {
        let view = QRScannerPreviewView()
        view.previewLayer.session = session.session
        view.previewLayer.videoGravity = .resizeAspectFill
        session.output.setMetadataObjectsDelegate(context.coordinator, queue: .main)
        return view
    }

    func updateUIView(_ uiView: QRScannerPreviewView, context: Context) {
        uiView.previewLayer.session = session.session
        context.coordinator.isPaused = isPaused
    }

    /// Called on the main queue (`setMetadataObjectsDelegate(_:queue: .main)`).
    /// The delegate method is nonisolated, as the protocol is; it reads the
    /// codes' strings (Sendable) there and hands only those to the main actor.
    @MainActor
    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        private let onCode: @MainActor (String) -> Void
        var isPaused = false
        private var lastValue: String?

        init(onCode: @escaping @MainActor (String) -> Void) {
            self.onCode = onCode
        }

        nonisolated func metadataOutput(
            _: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from _: AVCaptureConnection
        ) {
            let values: [String] = metadataObjects.compactMap { object in
                guard let code = object as? AVMetadataMachineReadableCodeObject,
                      code.type == .qr,
                      let value = code.stringValue, !value.isEmpty
                else {
                    return nil
                }
                return value
            }
            guard !values.isEmpty else { return }
            MainActor.assumeIsolated {
                self.deliver(values)
            }
        }

        private func deliver(_ values: [String]) {
            guard !isPaused else { return }
            for value in values where value != lastValue {
                lastValue = value
                onCode(value)
                return
            }
        }
    }
}

final class QRScannerPreviewView: UIView {
    let previewLayer = AVCaptureVideoPreviewLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        layer.addSublayer(previewLayer)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
    }
}
