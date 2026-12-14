import SwiftUI
import UIKit

/// One comparison with another device of the account (`OwnVerify`): which device, then the emoji, this device's
/// code and the other's scanned, or the two fingerprints; then how it ended. Closing it ends a running
/// comparison on both devices. No swipe closes it.
struct DeviceVerifySheet: View {
    enum Way: Hashable {
        case emoji, code, fingerprint
    }

    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var verify: OwnVerify
    /// the session the sheet opened with; the model's moves on under the same device
    let opened: OwnVerifySession
    @State private var way: Way = .emoji
    @State private var busy = false
    @State private var error: String?
    @State private var pasted = ""
    @State private var scans = false

    private var shown: OwnVerifySession { verify.shown ?? opened }
    private var session: TackyTypes.VerifySession { shown.session }
    /// the other device cannot compare emoji: the fingerprints or a code, one way
    private var isManual: Bool { session.state == "manual" }

    var body: some View {
        NavigationStack {
            KitForm {
                deviceSection
                switch session.state {
                case "done": doneSection
                case "cancelled": cancelledSection
                default: comparing
                }
                if let error {
                    Section {
                        KitFormError(text: error)
                    }
                }
            }
            .kitSheetFormBar(
                String(localized: "OwnVerify.title", defaultValue: "Verify device"),
                cancelTitle: shown.isRunning ? String(localized: .globalCancel) : String(localized: "OwnVerify.close", defaultValue: "Close"),
                onCancel: close
            )
            .navigationDestination(isPresented: $scans) {
                OwnVerifyScanPage { code in
                    scans = false
                    scan(code)
                }
            }
        }
        .interactiveDismissDisabled()
        .onChange(of: session.sid) { _, _ in
            error = nil
            way = .emoji
        }
    }

    // MARK: Which device

    private var deviceSection: some View {
        KitSection(note: String(
            localized: "OwnVerify.device.note",
            defaultValue: "Only verify a device that is in your hands. Verified devices share history and settings"
        )) {
            if env.accounts.count > 1 {
                KitValueRow(title: String(localized: "OmemoPrompt.account", defaultValue: "Account"), value: shown.account.rawValue)
            }
            KitValueRow(title: shown.deviceName, value: "#\(String(session.device))")
        }
    }

    // MARK: Comparing

    @ViewBuilder private var comparing: some View {
        Section {
            Picker(String(localized: "OwnVerify.way", defaultValue: "How to compare"), selection: Binding(get: { isManual && way == .emoji ? .fingerprint : way }, set: { way = $0 })) {
                if !isManual {
                    Text(String(localized: "OwnVerify.way.emoji", defaultValue: "Emoji")).tag(Way.emoji)
                }
                Text(String(localized: "OwnVerify.way.code", defaultValue: "QR code")).tag(Way.code)
                Text(String(localized: "OwnVerify.way.fingerprint", defaultValue: "Fingerprint")).tag(Way.fingerprint)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        switch isManual && way == .emoji ? .fingerprint : way {
        case .emoji: emojiSection
        case .code: codeSection
        case .fingerprint: fingerprintSection
        }
    }

    /// who started waits for the other device to be opened; the one that answers only waits for the keys to cross
    static func waitingTitle(role: String) -> String {
        role == "responder"
            ? String(localized: "OwnVerify.waiting.connect", defaultValue: "Connecting to the other device")
            : String(localized: "OwnVerify.waiting.open", defaultValue: "Open the app on the other device")
    }

    @ViewBuilder private var emojiSection: some View {
        if session.state == "waiting" {
            Section {
                waitingRow(Self.waitingTitle(role: session.role))
            }
        } else {
            KitSection(note: String(localized: "OwnVerify.emoji.note", defaultValue: "Compare the emoji on both devices")) {
                OwnVerifyEmojiGrid(emoji: session.emoji, names: session.names)
            }
            answers
        }
    }

    @ViewBuilder private var codeSection: some View {
        if let image = QRCodeImage.make(session.uri), !session.uri.isEmpty {
            KitSection(note: String(localized: "OwnVerify.code.note", defaultValue: "Scan this code on the other device")) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 240)
                    .padding(SharedStyle.Space.x8)
                    .background(Color.white)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(String(localized: "OwnVerify.code.label", defaultValue: "This device’s code"))
            }
        }
        KitSection {
            KitActionRow(title: String(localized: "OwnVerify.scan", defaultValue: "Scan the other device’s code"), systemImage: "qrcode.viewfinder") {
                scans = true
            }
            .disabled(busy)
            HStack(spacing: SharedStyle.Space.x8) {
                TextField(String(localized: "OwnVerify.paste", defaultValue: "Paste the code"), text: $pasted)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(SharedStyle.Fonts.body)
                Button(String(localized: "OwnVerify.paste.use", defaultValue: "Use")) {
                    scan(pasted)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .disabled(busy || pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    @ViewBuilder private var fingerprintSection: some View {
        KitSection(
            title: String(localized: "Omemo.devices.thisDevice", defaultValue: "This device"),
            note: nil
        ) {
            OMEMOFingerprintView(fingerprint: OMEMOFingerprint.normalized(session.ownFingerprint))
                .accessibilityValue(OMEMOFingerprint.spaced(session.ownFingerprint))
        }
        KitSection(
            title: shown.deviceName,
            note: String(localized: "OwnVerify.fingerprint.note", defaultValue: "Compare the fingerprints on both devices")
        ) {
            OMEMOFingerprintView(fingerprint: OMEMOFingerprint.normalized(session.fingerprint))
                .accessibilityValue(OMEMOFingerprint.spaced(session.fingerprint))
        }
        if session.state == "waiting" {
            Section {
                waitingRow(Self.waitingTitle(role: session.role))
            }
        } else {
            answers
        }
    }

    /// "They match" and "They don't match"; after ours, the wait for the other device's.
    @ViewBuilder private var answers: some View {
        Section {
            if session.confirmed {
                waitingRow(String(localized: "OwnVerify.waiting.other", defaultValue: "Waiting for the other device"))
            } else {
                KitActionRow(title: String(localized: "OwnVerify.match", defaultValue: "They match"), isWorking: busy) {
                    run { try await env.ownVerify.confirm() }
                }
                .disabled(busy)
            }
            KitActionRow(title: String(localized: "OwnVerify.mismatch", defaultValue: "They don’t match"), role: .destructive) {
                run { try await env.ownVerify.mismatch() }
            }
            .disabled(busy)
        }
    }

    private func waitingRow(_ text: String) -> some View {
        HStack(spacing: SharedStyle.Space.x12) {
            ProgressView()
            Text(text)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: How it ended

    private var doneSection: some View {
        Section {
            OwnVerifyOutcome(
                systemImage: "checkmark.shield.fill",
                tint: SharedStyle.Colors.Status.green,
                title: session.mutual
                    ? String(localized: "OwnVerify.done.mutual", defaultValue: "Devices verified")
                    : String(localized: "OwnVerify.done", defaultValue: "Device verified"),
                note: session.mutual ? nil : String(localized: "OwnVerify.done.oneWay", defaultValue: "Verify this device on the other one too")
            )
        }
    }

    @ViewBuilder private var cancelledSection: some View {
        Section {
            OwnVerifyOutcome(systemImage: "xmark.shield.fill", tint: SharedStyle.Colors.Status.red, title: Self.reason(session), note: nil)
        }
        Section {
            KitActionRow(title: String(localized: "OwnVerify.again", defaultValue: "Try again"), isWorking: busy) {
                run { try await env.ownVerify.start(shown.account, device: session.device) }
            }
            .disabled(busy)
        }
    }

    /// Why a comparison ended without verifying, in the person's words.
    static func reason(_ session: TackyTypes.VerifySession) -> String {
        switch session.reason {
        case "mismatch": String(localized: "OwnVerify.reason.mismatch", defaultValue: "The emoji didn’t match")
        case "timeout": String(localized: "OwnVerify.reason.timeout", defaultValue: "The other device didn’t answer")
        case "peer": String(localized: "OwnVerify.reason.peer", defaultValue: "Cancelled on the other device")
        case "user" where session.by == "peer": String(localized: "OwnVerify.reason.peer", defaultValue: "Cancelled on the other device")
        case "user": String(localized: "OwnVerify.reason.user", defaultValue: "Cancelled")
        default: String(localized: "OwnVerify.reason.failed", defaultValue: "Verification failed")
        }
    }

    /// A refused code in the person's words: libtacky's message starts with its code.
    static func scanError(_ error: any Error) -> String {
        let message = XMPPError.from(error).message
        if message.hasPrefix("BAD_URI") {
            return String(localized: "OwnVerify.scan.badCode", defaultValue: "This code is from another verification")
        }
        if message.hasPrefix("KEY_MISMATCH") {
            return String(localized: "OwnVerify.scan.keyMismatch", defaultValue: "The code’s key is not this device’s")
        }
        return message
    }

    // MARK: Actions

    private func scan(_ code: String) {
        let uri = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uri.isEmpty else { return }
        run(error: Self.scanError) {
            try await env.ownVerify.scan(uri)
            pasted = ""
        }
    }

    private func run(error words: @escaping (any Error) -> String = { XMPPError.from($0).message }, _ work: @escaping @MainActor () async throws -> Void) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await work()
            } catch {
                self.error = words(error)
            }
        }
    }

    private func close() {
        Task { await env.ownVerify.close() }
    }
}

/// The eight emoji in two rows of four, each over its name.
struct OwnVerifyEmojiGrid: View {
    let emoji: [String]
    let names: [String]

    var body: some View {
        Grid(horizontalSpacing: SharedStyle.Space.x8, verticalSpacing: SharedStyle.Space.x12) {
            ForEach([0, 4], id: \.self) { start in
                GridRow {
                    ForEach(start ..< min(start + 4, emoji.count), id: \.self) { index in
                        VStack(spacing: SharedStyle.Space.x4) {
                            Text(emoji[index])
                                .font(SharedStyle.Fonts.largeTitle)
                            Text(index < names.count ? names[index].capitalized : "")
                                .font(SharedStyle.Fonts.caption)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(index < names.count ? names[index] : emoji[index])
                    }
                }
            }
        }
        .padding(.vertical, SharedStyle.Space.x8)
    }
}

/// How a comparison ended: a shield, a line, and what is left to do.
struct OwnVerifyOutcome: View {
    let systemImage: String
    let tint: Color
    let title: String
    let note: String?

    var body: some View {
        VStack(spacing: SharedStyle.Space.x8) {
            Image(systemName: systemImage)
                .font(SharedStyle.Fonts.largeTitle)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title)
                .font(SharedStyle.Fonts.body.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.main)
            if let note {
                Text(note)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SharedStyle.Space.x12)
        .accessibilityElement(children: .combine)
    }
}
