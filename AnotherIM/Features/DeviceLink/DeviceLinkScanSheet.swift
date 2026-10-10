import AVFoundation
import SwiftUI
import UIKit

/// "Link this device" on the welcome screen (porting guide A1): scan the QR
/// code another device shows, or paste its text, and sign in with it
/// (`AppEnvironment.loginFromUri`: `account add_from_uri` + `enable`, waited
/// for). An invitation URI (`?roster;preauth=`) is told apart and named,
/// nothing else is done with it here. On success the sheet closes; the
/// environment's root state moves to main by itself.
struct DeviceLinkScanSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: DeviceLinkScanModel
    @State private var pasted = ""
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case pasted
    }

    init(env: AppEnvironment) {
        _model = StateObject(wrappedValue: DeviceLinkScanModel(env: env))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                Text(String(
                    localized: "DeviceLinkScan.subtitle",
                    defaultValue: "On a device that is already signed in, open the account's settings and choose Link a device. Point the camera at the code it shows."
                ))
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

                scanner

                if let notice = model.notice {
                    Text(notice)
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let error = model.error {
                    Text(error)
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: SharedStyle.Input.externalPadding) {
                    SharedInputView(header: String(localized: "DeviceLinkScan.paste", defaultValue: "Or paste the code")) {
                        UniversalInputCollection.TextField(
                            prompt: "xmpp:…?login",
                            text: $pasted,
                            focus: $focus,
                            fieldType: .pasted,
                            contentType: .URL,
                            keyboardType: .URL,
                            submitLabel: .go,
                            action: {
                                focus = nil
                                model.submit(pasted)
                            }
                        )
                    }

                    Button {
                        focus = nil
                        model.submit(pasted)
                    } label: {
                        if model.busy {
                            ProgressView()
                                .tint(SharedStyle.Colors.Text.primaryButton)
                        } else {
                            Text(String(localized: "DeviceLinkScan.signIn", defaultValue: "Sign in"))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.busy || pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if model.busy {
                    Text(String(localized: "DeviceLinkScan.busy", defaultValue: "Signing in…"))
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .padding(.horizontal, SharedStyle.Padding.default)
            .padding(.top, SharedStyle.Padding.default)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .sharedTopBar(
            title: String(localized: "DeviceLinkScan.title", defaultValue: "Link this device"),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "xmark"),
                    isEnabled: !model.busy,
                    action: {
                        dismiss()
                    }
                )
            }
        )
        .background(
            SharedStyle.Colors.Background.light
                .ignoresSafeArea()
        )
        .interactiveDismissDisabled(model.busy)
        .task {
            await model.requestCamera()
        }
        .onDisappear {
            model.stop()
        }
        .onChange(of: model.signedIn) { _, signedIn in
            if signedIn != nil {
                dismiss()
            }
        }
    }

    @ViewBuilder
    private var scanner: some View {
        ZStack {
            RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.medium)
                .fill(SharedStyle.Colors.Shape.black)

            switch model.camera {
            case .authorized:
                QRScannerView(session: model.session, isPaused: model.busy) { code in
                    model.scanned(code)
                }
                .clipShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.medium))

                RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                    .stroke(SharedStyle.Colors.Shape.white.opacity(0.8), lineWidth: 2)
                    .padding(36)

                if model.busy {
                    SharedStyle.Colors.Shape.black.opacity(0.5)
                    ProgressView()
                        .tint(SharedStyle.Colors.Text.white)
                }

            case .asking:
                ProgressView()
                    .tint(SharedStyle.Colors.Text.white)

            case .denied:
                VStack(spacing: SharedStyle.Spacing.default) {
                    Image(systemName: "camera.slash")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(SharedStyle.Colors.Text.white)
                    Text(String(
                        localized: "DeviceLinkScan.camera.denied",
                        defaultValue: "Camera access is off for another.im. Allow it in Settings, or paste the code below."
                    ))
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, SharedStyle.Padding.default)
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text(String(localized: "DeviceLinkScan.camera.settings", defaultValue: "Open Settings"))
                    }
                    .buttonStyle(MicroButtonStyle())
                }

            case .unavailable:
                VStack(spacing: SharedStyle.Spacing.default) {
                    Image(systemName: "camera.slash")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(SharedStyle.Colors.Text.white)
                    Text(String(localized: "DeviceLinkScan.camera.none", defaultValue: "No camera here. Paste the code below."))
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.white)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 320)
    }
}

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
            notice = String(
                localized: "DeviceLinkScan.invitation",
                defaultValue: "That is an invitation to a contact, not a sign-in code. Sign in first, then open it from a chat."
            )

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

private struct QRScannerView: UIViewRepresentable {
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

private final class QRScannerPreviewView: UIView {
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
