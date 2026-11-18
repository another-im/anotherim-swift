import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Link a device" on the account page (porting guide A1, `DeviceLink.cpp`):
/// asks `account link_device {acc}` -- a request that takes as long as a
/// connect -- and draws the answer's `uri` as a QR code with its text and
/// Copy. The code leaves with the sheet; the token it carries stays valid
/// on the server until it is used or expires (XEP-0484 FAST).
struct DeviceLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: DeviceLinkModel

    init(env: AppEnvironment, account: BareJID) {
        _model = StateObject(wrappedValue: DeviceLinkModel(env: env, account: account))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: SharedStyle.Space.x32) {
                VStack(spacing: SharedStyle.Space.x12) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                    Text(String(
                        localized: "DeviceLink.subtitle",
                        defaultValue: "Sign this account in on another device without its password: show it this code, or paste the text."
                    ))
                    .font(SharedStyle.Fonts.callout)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    Text(model.account.rawValue)
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                }

                if let uri = model.uri {
                    codeCard(uri)
                }

                if let error = model.error {
                    Text(error)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    model.link()
                } label: {
                    if model.busy {
                        ProgressView()
                            .tint(SharedStyle.Colors.Text.primaryButton)
                    } else {
                        Text(model.uri == nil
                            ? String(localized: "DeviceLink.show", defaultValue: "Show a sign-in code")
                            : String(localized: "DeviceLink.renew", defaultValue: "New code"))
                    }
                }
                .buttonStyle(model.uri == nil ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(SecondaryButtonStyle()))
                .disabled(model.busy)

                if model.busy {
                    Text(String(localized: "DeviceLink.busy", defaultValue: "Asking the server for a code…"))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }

                Text(String(
                    localized: "DeviceLink.note",
                    defaultValue: "The code disappears when this sheet closes. The token it carries stays valid on the server until it is used or expires."
                ))
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.top, SharedStyle.Space.x16)
            .padding(.bottom, SharedStyle.Space.x32)
        }
        .sharedTopBar(
            title: String(localized: "DeviceLink.title", defaultValue: "Link a device"),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "xmark"),
                    action: {
                        dismiss()
                    }
                )
            }
        )
        .sharedTopBarOverWindow()
        .background(
            SharedStyle.Colors.Background.light
                .ignoresSafeArea()
        )
        .onDisappear {
            model.reset()
        }
    }

    private func codeCard(_ uri: String) -> some View {
        VStack(spacing: SharedStyle.Space.x12) {
            if let image = model.qrImage {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 260)
                    .padding(SharedStyle.Space.x8)
                    .background {
                        RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                            .fill(Color.white)
                    }
                    .accessibilityLabel(String(localized: "DeviceLink.qr.accessibility", defaultValue: "Sign-in code"))
            }

            Text(uri)
                .font(SharedStyle.Fonts.caption2.monospaced())
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                // A sign-in link is a credential: this device only (no
                // Universal Clipboard), and gone from the pasteboard in two minutes.
                UIPasteboard.general.setItems(
                    [[UTType.utf8PlainText.identifier: uri]],
                    options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120)]
                )
                model.copied = true
            } label: {
                Label(
                    model.copied
                        ? String(localized: "DeviceLink.copied", defaultValue: "Copied")
                        : String(localized: "DeviceLink.copy", defaultValue: "Copy"),
                    systemImage: model.copied ? "checkmark" : "doc.on.doc"
                )
            }
            .buttonStyle(MicroButtonStyle())
        }
        .padding(SharedStyle.Space.x16)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                .fill(SharedStyle.Colors.Shape.white)
                .stroke(SharedStyle.Colors.Shape.lightBorder, lineWidth: 1)
        }
    }
}

/// A button style chosen at run time, for the one button that is primary
/// before a code exists and secondary after.
private struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View {
        make(configuration)
    }
}

// MARK: - The model

@MainActor
final class DeviceLinkModel: ObservableObject {
    @Published private(set) var uri: String?
    @Published private(set) var qrImage: UIImage?
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published var copied = false

    let account: BareJID
    private let env: AppEnvironment
    private var task: Task<Void, Never>?
    private var run: UInt64 = 0

    init(env: AppEnvironment, account: BareJID) {
        self.env = env
        self.account = account
    }

    deinit {
        task?.cancel()
    }

    func link() {
        guard !busy else { return }
        guard let api = try? env.api() else {
            error = XMPPError.notRunning.message
            return
        }
        error = nil
        copied = false
        // The old code goes as the new one is asked for, so the QR on screen
        // is never one the server may already have rotated away from.
        uri = nil
        qrImage = nil
        busy = true
        run &+= 1
        let thisRun = run
        let acc = account.rawValue
        task = Task { [weak self] in
            do {
                let link = try await api.accountLinkDevice(acc)
                guard let self, self.run == thisRun else { return }
                self.busy = false
                if link.uri.isEmpty {
                    self.error = String(localized: "DeviceLink.error.empty", defaultValue: "The server answered without a code.")
                    return
                }
                self.uri = link.uri
                self.qrImage = QRCodeImage.make(link.uri)
            } catch {
                guard let self, self.run == thisRun else { return }
                self.busy = false
                self.error = error.localizedDescription
            }
        }
    }

    /// A code is for one showing; the next opening starts without one.
    func reset() {
        run &+= 1
        task?.cancel()
        task = nil
        busy = false
        uri = nil
        qrImage = nil
        copied = false
        error = nil
    }
}

// MARK: - The QR code

/// CoreImage's `CIQRCodeGenerator`, scaled with nearest-neighbour sampling
/// so every module stays a crisp square.
enum QRCodeImage {
    static func make(_ text: String, modulePixels: CGFloat = 10) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output
            .samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: modulePixels, y: modulePixels))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
