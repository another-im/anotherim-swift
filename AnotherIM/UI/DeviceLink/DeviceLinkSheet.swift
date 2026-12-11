import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Link a device" on the account's page: asks the server for a sign-in code, a request that takes as long as
/// a connect, and draws the answer as a QR code with its text and Copy. The code leaves with the sheet; the
/// token it carries stays valid on the server until it is used or expires (XEP-0484).
struct DeviceLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: DeviceLinkModel

    init(env: AppEnvironment, account: BareJID) {
        _model = StateObject(wrappedValue: DeviceLinkModel(env: env, account: account))
    }

    /// over a model that may already hold a code
    init(model: DeviceLinkModel) {
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: SharedStyle.Space.x24) {
                head
                if let uri = model.uri {
                    codeCard(uri)
                }
                if let error = model.error {
                    KitFormError(text: error)
                }
                VStack(spacing: SharedStyle.Space.x12) {
                    if model.uri == nil {
                        ask.buttonStyle(.kitPrimary)
                    } else {
                        ask.buttonStyle(.kitSecondary)
                    }
                    if model.busy {
                        Text(String(localized: "DeviceLink.busy", defaultValue: "Asking the server for a code…"))
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
                Text(String(
                    localized: "DeviceLink.note",
                    defaultValue: "The code is gone when this sheet closes. Its token stays valid on the server until used or expired"
                ))
                .font(SharedStyle.Fonts.footnote)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.top, SharedStyle.Space.x16)
            .padding(.bottom, SharedStyle.Space.x32)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitSheetBar(String(localized: "DeviceLink.title", defaultValue: "Link a device"), subtitle: model.account.rawValue, close: { dismiss() })
        .onDisappear {
            model.reset()
        }
    }

    private var head: some View {
        Text(String(
            localized: "DeviceLink.subtitle",
            defaultValue: "Show this code to your other device, or paste the text there. No password needed"
        ))
        .font(SharedStyle.Fonts.subheadline)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var ask: some View {
        Button {
            model.link()
        } label: {
            if model.busy {
                ProgressView()
            } else {
                Text(model.uri == nil
                    ? String(localized: "DeviceLink.show", defaultValue: "Show a sign-in code")
                    : String(localized: "DeviceLink.renew", defaultValue: "New code"))
            }
        }
        .disabled(model.busy)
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
                    .background(Color.white, in: RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous))
                    .accessibilityLabel(String(localized: "DeviceLink.qr.accessibility", defaultValue: "Sign-in code"))
            }
            Text(uri)
                .font(SharedStyle.Fonts.caption.monospaced())
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .lineLimit(6)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: { copy(uri) }, label: {
                Label(
                    model.copied
                        ? String(localized: "DeviceLink.copied", defaultValue: "Copied")
                        : String(localized: "DeviceLink.copy", defaultValue: "Copy"),
                    systemImage: model.copied ? "checkmark" : "doc.on.doc"
                )
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .frame(minHeight: SharedStyle.Size.hitTarget)
            })
            .buttonStyle(.plain)
        }
        .padding(SharedStyle.Space.x16)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
    }

    /// a sign-in link is a credential: this device only, and gone from the pasteboard in two minutes
    private func copy(_ uri: String) {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: uri]],
            options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120)]
        )
        model.copied = true
    }
}
