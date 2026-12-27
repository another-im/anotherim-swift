import SwiftUI

/// another device of the account (`OwnVerify`): the emoji, this device's code and the other's scanned, or the two
/// fingerprints. closing it ends a running comparison on both devices; no swipe closes it
struct VerifyOwnDevice: View {
    enum Way: Hashable {
        case emoji, code, fingerprint
    }

    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var verify: OwnVerify
    /// the session the sheet opened with; the model's moves on under the same device
    let opened: OwnVerifySession
    @ObservedObject private var draft: VerifyOwnDraft
    @ObservedObject private var work: VerifyWork
    @State private var scans = false

    private var shown: OwnVerifySession { verify.shown ?? opened }
    private var session: TackyTypes.VerifySession { shown.session }
    private var ways: [VerifyWay<Way>] { Self.ways(session) }
    private var way: Way { ways.contains { $0.id == draft.way } ? draft.way : .fingerprint }

    init(verify: OwnVerify, opened: OwnVerifySession, draft: VerifyOwnDraft) {
        self.verify = verify
        self.opened = opened
        self.draft = draft
        work = draft.work
    }

    var body: some View {
        NavigationStack {
            VerifyFrame(
                head: head,
                ways: ways,
                way: Binding(get: { way }, set: { pick($0) }),
                outcome: Self.outcome(session),
                error: work.error,
                isWorking: work.isBusy,
                isWhole: way != .code || !draft.paste.isOpen,
                actions: actions,
                closeTitle: shown.isRunning ? String(localized: .globalCancel) : String(localized: "OwnVerify.close", defaultValue: "Close"),
                onClose: close
            ) {
                switch way {
                case .emoji: emojiSection
                case .code: codeSection
                case .fingerprint: fingerprintSection
                }
            }
            .navigationDestination(isPresented: $scans) {
                VerifyScanPage { code in
                    scans = false
                    scan(code)
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private func pick(_ way: Way) {
        draft.way = way
        draft.paste = VerifyPaste()
    }

    private var head: VerifyHead {
        VerifyHead(
            name: shown.deviceName,
            detail: env.accounts.count > 1 ? "#\(session.device) · \(shown.account.rawValue)" : "#\(session.device)",
            line: line
        )
    }

    private var line: String? {
        switch way {
        case .emoji: session.state == "waiting" ? nil : String(localized: "OwnVerify.emoji.note", defaultValue: "Compare the emoji with the device in your hands")
        case .code: VerifyCodeImage.image(session.uri) == nil ? nil : String(localized: "OwnVerify.code.note", defaultValue: "Scan this with the device in your hands")
        case .fingerprint: String(localized: "OwnVerify.fingerprint.note", defaultValue: "Compare both keys with the device in your hands")
        }
    }

    /// a device that cannot compare emoji (`manual`) has the code and the fingerprints
    static func ways(_ session: TackyTypes.VerifySession) -> [VerifyWay<Way>] {
        let emoji = VerifyWay(id: Way.emoji, title: String(localized: "OwnVerify.way.emoji", defaultValue: "Emoji"))
        return (session.state == "manual" ? [] : [emoji]) + [
            VerifyWay(id: .code, title: String(localized: "OwnVerify.way.code", defaultValue: "QR code")),
            VerifyWay(id: .fingerprint, title: String(localized: "OwnVerify.way.fingerprint", defaultValue: "Fingerprint"))
        ]
    }

    // MARK: The ways

    /// what a verified device gets, whichever way it is compared
    private static var consequence: String { String(localized: "OwnVerify.consequence", defaultValue: "Verified devices share history and settings") }

    /// who started waits for the other device to be opened; the one that answers only waits for the keys to cross
    static func waitingTitle(role: String) -> String {
        role == "responder"
            ? String(localized: "OwnVerify.waiting.connect", defaultValue: "Connecting to the other device")
            : String(localized: "OwnVerify.waiting.open", defaultValue: "Open the app on the other device")
    }

    @ViewBuilder private var emojiSection: some View {
        if session.state != "waiting" {
            KitSection(note: Self.consequence) {
                VerifyEmojiGrid(emoji: session.emoji, names: session.names)
            }
        }
        waitingSection
    }

    @ViewBuilder private var codeSection: some View {
        if let image = VerifyCodeImage.image(session.uri) {
            KitSection(note: Self.consequence) { VerifyCodeImage(image: image) }
        }
        if draft.paste.isOpen {
            KitSection {
                VerifyPasteRow(paste: $draft.paste, isWorking: work.isBusy) { scan(draft.paste.text) }
            }
        }
    }

    @ViewBuilder private var fingerprintSection: some View {
        KitSection(title: String(localized: "Omemo.devices.thisDevice", defaultValue: "This device")) {
            OMEMOFingerprintView(fingerprint: OMEMOFingerprint.normalized(session.ownFingerprint))
                .accessibilityValue(OMEMOFingerprint.spaced(session.ownFingerprint))
        }
        KitSection(title: shown.deviceName, note: Self.consequence) {
            OMEMOFingerprintView(fingerprint: OMEMOFingerprint.normalized(session.fingerprint))
                .accessibilityValue(OMEMOFingerprint.spaced(session.fingerprint))
        }
        waitingSection
    }

    /// for the other device to come, then for its answer once ours is given
    @ViewBuilder private var waitingSection: some View {
        if session.state == "waiting" {
            Section { VerifyWaitingRow(text: Self.waitingTitle(role: session.role)) }
        } else if session.confirmed {
            Section { VerifyWaitingRow(text: String(localized: "OwnVerify.waiting.other", defaultValue: "Waiting for the other device")) }
        }
    }

    // MARK: The answers

    var actions: [VerifyAction] {
        switch session.state {
        case "done":
            return []

        case "cancelled":
            return [VerifyAction(title: String(localized: "OwnVerify.again", defaultValue: "Try again")) {
                run { try await verify.start(shown.account, device: session.device) }
            }]

        default:
            if way == .code {
                return [VerifyAction(title: String(localized: "OwnVerify.scan.title", defaultValue: "Scan the code"), systemImage: "qrcode.viewfinder") {
                    scans = true
                }] + VerifyPasteRow.opening($draft.paste)
            }
            if session.state == "waiting" { return [] }
            let match = VerifyAction(title: String(localized: "OwnVerify.match", defaultValue: "They match")) {
                run { try await verify.confirm() }
            }
            let mismatch = VerifyAction(title: String(localized: "OwnVerify.mismatch", defaultValue: "They don’t match"), kind: .destructive) {
                run { try await verify.mismatch() }
            }
            return session.confirmed ? [mismatch] : [match, mismatch]
        }
    }

    func scan(_ code: String) {
        let uri = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uri.isEmpty else { return }
        run(error: Self.scanError) {
            try await verify.scan(uri)
            draft.paste = VerifyPaste()
        }
    }

    private func run(error words: @escaping (any Error) -> String = { XMPPError.from($0).message }, _ act: @escaping @MainActor () async throws -> Void) {
        work.run(error: words, act)
    }

    private func close() {
        Task { await verify.close() }
    }

    // MARK: How it ended

    static func outcome(_ session: TackyTypes.VerifySession) -> VerifyOutcome? {
        switch session.state {
        case "done" where session.mutual:
            VerifyOutcome(kind: .verified, title: String(localized: "OwnVerify.done.mutual", defaultValue: "Devices verified"))

        case "done":
            VerifyOutcome(
                kind: .verified,
                title: String(localized: "OwnVerify.done", defaultValue: "Device verified"),
                note: String(localized: "OwnVerify.done.oneWay", defaultValue: "Verify this device on the other one too")
            )

        case "cancelled": VerifyOutcome(kind: .failed, title: reason(session))
        default: nil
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

    /// A refused code in the person's words: libtacky's message starts with its code, and BAD_URI has several reasons.
    static func scanError(_ error: any Error) -> String {
        let message = XMPPError.from(error).message
        if message.hasPrefix("BAD_URI") {
            if message.contains("another verification") {
                return String(localized: "OwnVerify.scan.badCode", defaultValue: "This code is from another verification. Use the one shown now")
            }
            if message.contains("another account") {
                return String(localized: "OwnVerify.scan.otherAccount", defaultValue: "This code is from another account. Use the one on your other device")
            }
            return String(localized: "OwnVerify.scan.unreadable", defaultValue: "Couldn’t read that code. Use the one on your other device")
        }
        if message.hasPrefix("KEY_MISMATCH") {
            return String(localized: "OwnVerify.scan.keyMismatch", defaultValue: "The code has another key. Check that it is the right device")
        }
        if message.hasPrefix("NO_SESSION") {
            return String(localized: "OwnVerify.scan.ended", defaultValue: "This verification ended. Close it and start again")
        }
        return String(localized: "OwnVerify.scan.failed", defaultValue: "Couldn’t verify. Try again")
    }
}

/// the way picked, what is pasted and why it was refused, for one comparison. held by the page that opens the sheet, as
/// `VerifyCodeReader`
@MainActor
final class VerifyOwnDraft: ObservableObject {
    @Published var way: VerifyOwnDevice.Way
    @Published var paste: VerifyPaste
    let work = VerifyWork()

    init(way: VerifyOwnDevice.Way = .emoji, paste: VerifyPaste = VerifyPaste()) {
        self.way = way
        self.paste = paste
    }
}

/// The eight emoji in two rows of four, each over its name; one under the other beside their names where the text is
/// too large for four.
private struct VerifyEmojiGrid: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let emoji: [String]
    let names: [String]

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
                    ForEach(emoji.indices, id: \.self) { index in
                        HStack(spacing: SharedStyle.Space.x12) { cell(index, font: SharedStyle.Fonts.body) }
                            .modifier(VerifyEmojiVoice(name: name(index), emoji: emoji[index]))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Grid(horizontalSpacing: SharedStyle.Space.x8, verticalSpacing: SharedStyle.Space.x12) {
                    ForEach([0, 4], id: \.self) { start in
                        GridRow {
                            ForEach(start ..< max(start, min(start + 4, emoji.count)), id: \.self) { index in
                                VStack(spacing: SharedStyle.Space.x4) {
                                    cell(index, font: SharedStyle.Fonts.caption)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .frame(maxWidth: .infinity)
                                .modifier(VerifyEmojiVoice(name: name(index), emoji: emoji[index]))
                            }
                        }
                    }
                }
            }
        }
        .padding(.vertical, SharedStyle.Space.x8)
    }

    private func name(_ index: Int) -> String {
        index < names.count ? names[index] : ""
    }

    @ViewBuilder private func cell(_ index: Int, font: Font) -> some View {
        Text(emoji[index])
            .font(SharedStyle.Fonts.largeTitle)
        Text(name(index).capitalized)
            .font(font)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
    }
}

private struct VerifyEmojiVoice: ViewModifier {
    let name: String
    let emoji: String

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name.isEmpty ? emoji : name)
    }
}
