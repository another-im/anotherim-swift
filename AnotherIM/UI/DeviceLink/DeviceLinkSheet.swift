import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Link a device, from the account's page, as a sheet on the kit: what it does and for which account, then Show a
/// sign-in code (`account link_device`, as long as a connect), the code on white with its text and Copy, and New
/// code; the code leaves with the sheet, its token stays valid on the server until used or expired (XEP-0484 FAST).
struct DeviceLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: DeviceLinkModel

    init(env: AppEnvironment, account: BareJID) {
        _model = StateObject(wrappedValue: DeviceLinkModel(env: env, account: account))
    }

    var body: some View {
        Form {
            Section {
                KitFormHead(
                    title: model.account.rawValue,
                    subtitle: String(localized: "DeviceLink.subtitle", defaultValue: "Show this code to your other device, or paste the text there. No password needed")
                ) {
                    KitGlyphAvatar(systemImage: "qrcode", size: .large)
                }
            }
            if let uri = model.uri {
                codeSection(uri)
            }
            if let error = model.error {
                Section {
                    KitFormError(text: error)
                }
            }
            KitSection(note: String(localized: "DeviceLink.note", defaultValue: "The code is gone when this sheet closes. Its token stays valid on the server until used or expired")) {
                Button {
                    model.link()
                } label: {
                    if model.busy {
                        HStack(spacing: SharedStyle.Space.x8) {
                            ProgressView()
                                .tint(model.uri == nil ? .white : SharedStyle.Colors.Elements.active)
                            Text(String(localized: "DeviceLink.busy", defaultValue: "Asking the server for a code…"))
                        }
                    } else {
                        Text(model.uri == nil
                            ? String(localized: "DeviceLink.show", defaultValue: "Show a sign-in code")
                            : String(localized: "DeviceLink.renew", defaultValue: "New code"))
                    }
                }
                .buttonStyle(KitButtonStyle(kind: model.uri == nil ? .primary : .secondary))
                .disabled(model.busy)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitSheetBar(String(localized: "DeviceLink.title", defaultValue: "Link a device")) { dismiss() }
        .onDisappear { model.reset() }
    }

    private func codeSection(_ uri: String) -> some View {
        Section {
            VStack(spacing: SharedStyle.Space.x12) {
                if let image = model.qrImage {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .padding(SharedStyle.Space.x12)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
                        .frame(maxWidth: 260)
                        .accessibilityLabel(String(localized: "DeviceLink.qr.accessibility", defaultValue: "Sign-in code"))
                }
                Text(uri)
                    .font(SharedStyle.Fonts.caption.monospaced())
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .lineLimit(6)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SharedStyle.Space.x8)
            KitActionRow(
                title: model.copied ? String(localized: "DeviceLink.copied", defaultValue: "Copied") : String(localized: "DeviceLink.copy", defaultValue: "Copy"),
                systemImage: model.copied ? "checkmark" : "document.on.document"
            ) {
                // a sign-in link is a credential: this device only (no Universal Clipboard), gone in two minutes
                UIPasteboard.general.setItems(
                    [[UTType.utf8PlainText.identifier: uri]],
                    options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: 120)]
                )
                model.copied = true
            }
        }
    }
}
