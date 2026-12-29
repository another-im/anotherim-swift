import SwiftUI
import UIKit

/// Invite a contact (web's views/invite-sheet.ts): a single-use link drawn as a QR code to show in person, Copy link,
/// Share and New code under it; below, the place to paste one received. Opened with `acceptURI` (a link handed to the
/// app) it starts on the accept half with it filled in.
struct InviteContactSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: InviteCodeModel
    @FocusState private var pasteFocused: Bool

    init(env: AppEnvironment, acceptURI: String? = nil) {
        _model = StateObject(wrappedValue: InviteCodeModel(env: env, acceptURI: acceptURI))
    }

    var body: some View {
        KitForm {
            if model.accounts.count > 1 {
                Section {
                    Picker(String(localized: "Invite.account", defaultValue: "Account"), selection: Binding(get: { model.account }, set: { model.choose($0) })) {
                        ForEach(model.accounts, id: \.self) { account in
                            Text(account.rawValue).tag(Optional(account))
                        }
                    }
                    .font(SharedStyle.Fonts.body)
                }
            }
            codeSection
            acceptSection
        }
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitSheetBar(String(localized: "Invite.title", defaultValue: "Invite a contact")) { dismiss() }
        .task { await model.start() }
        .onChange(of: model.handedOff) { _, handedOff in
            // a sign-in code pasted here goes to the link inbox, which asks about it once this sheet is gone
            if handedOff { dismiss() }
        }
    }

    private var codeSection: some View {
        KitSection(note: String(localized: "Invite.subtitle", defaultValue: "Let them scan this, or send them the link. It works once")) {
            VStack(spacing: SharedStyle.Space.x12) {
                qrCode
                if !model.uri.isEmpty {
                    Text(model.uri)
                        .kitNoHyphens()
                        .font(SharedStyle.Fonts.caption2.monospaced())
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .lineLimit(4)
                        .accessibilityLabel(String(localized: "Invite.link", defaultValue: "Invitation link"))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SharedStyle.Space.x8)
            KitActionRow(
                title: model.copied
                    ? String(localized: "Invite.copied", defaultValue: "Link copied")
                    : String(localized: "Invite.copy", defaultValue: "Copy link"),
                systemImage: model.copied ? "checkmark" : "doc.on.doc"
            ) {
                model.copy()
            }
            .disabled(model.uri.isEmpty)
            if let url = URL(string: model.uri), !model.uri.isEmpty {
                ShareLink(item: url) {
                    HStack(spacing: SharedStyle.Space.x12) {
                        KitIconTile(systemImage: "square.and.arrow.up", tint: Color(.systemBlue))
                        Text(String(localized: "Invite.share", defaultValue: "Share"))
                            .font(SharedStyle.Fonts.body)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            KitActionRow(title: String(localized: "Invite.new", defaultValue: "New code"), systemImage: "arrow.clockwise", isWorking: model.busy && model.pasted.isEmpty) {
                model.create()
            }
            .disabled(model.busy || model.account == nil)
        }
    }

    private var qrCode: some View {
        let side = min(SharedStyle.scaled(220), 280)
        return ZStack {
            RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous)
                .fill(Color.white)
            if let image = model.qrImage {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(SharedStyle.Space.x8)
                    .accessibilityLabel(String(localized: "Invite.qr.accessibility", defaultValue: "Invitation code"))
            } else if model.busy, model.pasted.isEmpty {
                VStack(spacing: SharedStyle.Space.x4) {
                    ProgressView()
                        .tint(.gray)
                    Text(String(localized: "Invite.making", defaultValue: "Making a code…"))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(Color(white: 0.33))
                }
            } else {
                Image(systemName: "qrcode")
                    .font(SharedStyle.Fonts.shapeGlyph(side * 0.2, weight: .light))
                    .foregroundStyle(Color(white: 0.75))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: side, height: side)
    }

    private var acceptSection: some View {
        Section {
            HStack(spacing: SharedStyle.Space.x8) {
                TextField(text: $model.pasted, prompt: Text(verbatim: "xmpp:…?roster;preauth=…")) {
                    Text(String(localized: "Invite.received", defaultValue: "Received an invitation?"))
                }
                .font(SharedStyle.Fonts.body)
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($pasteFocused)
                .onSubmit(model.accept)
                Button(String(localized: "Invite.accept", defaultValue: "Accept"), action: model.accept)
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
                    .tint(SharedStyle.Colors.Elements.active)
                    .disabled(model.busy || model.pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            KitSectionTitle(text: String(localized: "Invite.received", defaultValue: "Received an invitation?"))
        } footer: {
            if !model.accepted.isEmpty {
                Text(String(localized: "Invite.accepted", defaultValue: "Contact request sent to \(model.accepted)"))
                    .font(SharedStyle.Fonts.sectionNote)
                    .foregroundStyle(SharedStyle.Colors.Status.green)
            } else if !model.error.isEmpty {
                KitSectionNote(text: model.error, isProblem: true)
            }
        }
    }
}
