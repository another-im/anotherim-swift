import SwiftUI

/// the other end of a secret chat: a question only they can answer, or both fingerprints compared (anotherim-js
/// secret-chats.ts)
struct VerifySecretChat: View {
    enum Way: Hashable {
        case question, fingerprints
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var secret: SecretSession
    let name: String
    @State private var way: Way
    @State private var question = ""
    @State private var answer = ""
    @State private var ownKey: String
    @StateObject private var work: VerifyWork

    init(
        secret: SecretSession,
        name: String,
        way: Way? = nil,
        ownKey: String = "",
        answer: String = "",
        work: @autoclosure @escaping () -> VerifyWork = VerifyWork()
    ) {
        self.secret = secret
        self.name = name
        _way = State(initialValue: way ?? (secret.phase == .keyChanged ? .fingerprints : .question))
        _ownKey = State(initialValue: ownKey)
        _answer = State(initialValue: answer)
        _work = StateObject(wrappedValue: work())
    }

    private var isEncrypted: Bool { secret.phase == .keyChanged || secret.takesWords }
    private var isUnverified: Bool { secret.state.trust == .untrusted || secret.phase == .keyChanged }
    /// the key nothing is sent to until the person has seen it
    private var heldKey: String? { secret.phase == .keyChanged ? secret.state.fingerprint : nil }
    /// a success counts only while libtacky trusts the key
    private var check: SecretSession.Check { secret.check == .succeeded && isUnverified ? .none : secret.check }
    private var isAsked: Bool {
        if case .asked = secret.check { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            VerifyFrame(
                head: VerifyHead(name: name, detail: SecretWords.title, line: line),
                ways: isEncrypted ? Self.ways : [],
                way: $way,
                outcome: outcome,
                keepsWays: true,
                error: work.error,
                isWorking: work.isBusy,
                isCompared: isEncrypted && way == .fingerprints,
                actions: actions,
                onClose: { dismiss() },
                content: { content }
            )
        }
        .onChange(of: isAsked) { _, asked in
            if asked { way = .question }
        }
        .onChange(of: heldKey) { _, key in
            if key != nil { way = .fingerprints }
        }
        .onChange(of: secret.check) { _, _ in answer = "" }
        .task {
            ownKey = await (try? env.api().otrOwnFingerprint(secret.owner.rawValue)) ?? ownKey
        }
    }

    static var ways: [VerifyWay<Way>] {
        [
            VerifyWay(id: .question, title: String(localized: "SecretChat.verify.question", defaultValue: "Question")),
            VerifyWay(id: .fingerprints, title: String(localized: "SecretChat.verify.fingerprints", defaultValue: "Fingerprints"))
        ]
    }

    private var line: String? {
        guard isEncrypted else { return nil }
        if way == .fingerprints {
            return secret.state.fingerprint.isEmpty
                ? nil
                : String(localized: "SecretChat.verify.compare", defaultValue: "Compare both with what \(name) sees, in a call or in person")
        }
        switch check {
        case .running: return nil

        case .asked(let question):
            return question.isEmpty
                ? String(localized: "SecretChat.verify.asks.secret", defaultValue: "Type the secret you both know, exactly as you agreed")
                : String(localized: "SecretChat.verify.asks", defaultValue: "\(name) asks")

        case .none, .succeeded, .failed, .aborted:
            return String(localized: "SecretChat.verify.note", defaultValue: "Ask what only \(name) can answer")
        }
    }

    @ViewBuilder private var content: some View {
        if !isEncrypted {
            note(String(localized: "SecretChat.verify.notEncrypted", defaultValue: "The secret chat is not encrypted now"))
        } else {
            switch way {
            case .question: questionWay
            case .fingerprints: fingerprintWay
            }
        }
    }

    var outcome: VerifyOutcome? {
        guard isEncrypted else { return nil }
        if way == .question { return Self.outcome(check, name: name) }
        return secret.isMatched && !isUnverified ? VerifyOutcome(kind: .verified, title: OMEMOTrustLevel.verified.title) : nil
    }

    static func outcome(_ check: SecretSession.Check, name: String) -> VerifyOutcome? {
        switch check {
        case .succeeded: VerifyOutcome(kind: .verified, title: SecretWords.verified(name))

        case .failed:
            VerifyOutcome(
                kind: .failed,
                title: SecretWords.mismatch,
                note: String(localized: "SecretChat.verify.failed.note", defaultValue: "It may not be \(name), or it was typed differently")
            )

        case .aborted: VerifyOutcome(kind: .cancelled, title: SecretWords.cancelled)
        case .none, .asked, .running: nil
        }
    }

    // MARK: The question

    @ViewBuilder private var questionWay: some View {
        switch check {
        case .asked(let question): asked(question)

        case .running:
            Section { VerifyWaitingRow(text: String(localized: "SecretChat.verify.running", defaultValue: "Waiting for \(name)’s answer…")) }

        case .none, .succeeded, .failed, .aborted: asking
        }
    }

    private var asking: some View {
        KitSection {
            field(String(localized: "SecretChat.verify.question.field", defaultValue: "Question (optional)"), $question, id: "question")
            field(
                question.isEmpty
                    ? String(localized: "SecretChat.verify.secret.field", defaultValue: "Shared secret")
                    : String(localized: "SecretChat.verify.answer.field", defaultValue: "Answer"),
                $answer,
                id: "answer"
            )
        }
    }

    private func asked(_ question: String) -> some View {
        KitSection {
            if !question.isEmpty {
                Text(question)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            field(String(localized: "SecretChat.verify.yourAnswer", defaultValue: "Your answer"), $answer, id: "answer")
        }
    }

    /// both sides must type the same: nothing is corrected or capitalised
    private func field(_ title: String, _ text: Binding<String>, id: String) -> some View {
        TextField(title, text: text)
            .font(SharedStyle.Fonts.body)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .verifyField(id)
            .id(id)
    }

    // MARK: The fingerprints

    @ViewBuilder private var fingerprintWay: some View {
        let key = secret.state.fingerprint
        if key.isEmpty {
            note(String(localized: "SecretChat.verify.noKey", defaultValue: "Their key arrives once the secret chat is set up"))
        } else {
            if secret.phase == .keyChanged {
                Section { KitFormError(text: SecretWords.keyChanged(name)) }
            }
            KitSection(title: name) { SharedOMEMOKeyGroups(fingerprint: key) }
            KitSection(title: String(localized: "Omemo.devices.thisDevice", defaultValue: "This device")) {
                SharedOMEMOKeyGroups(fingerprint: ownKey)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Section {
            Text(text)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
    }

    // MARK: The answers

    var actions: [VerifyAction] {
        guard isEncrypted else { return [] }
        return way == .question ? questionActions : fingerprintActions
    }

    private var questionActions: [VerifyAction] {
        let isTyped = !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch check {
        case .none:
            return [VerifyAction(title: String(localized: "SecretChat.verify.ask", defaultValue: "Verify"), isEnabled: isTyped) {
                run { try await secret.ask(question, answer: answer) }
            }]

        case .asked:
            return [
                VerifyAction(title: SecretWords.answer, isEnabled: isTyped) { run { try await secret.reply(answer) } },
                VerifyAction(title: SecretWords.decline, kind: .destructive) { run { try await secret.abortCheck() } }
            ]

        case .running:
            return [VerifyAction(title: String(localized: .globalCancel), kind: .destructive) { run { try await secret.abortCheck() } }]

        case .succeeded:
            return [unmark(secret.state.fingerprint)]

        case .failed, .aborted:
            return [VerifyAction(title: SecretWords.tryAgain) { secret.closeCheck() }]
        }
    }

    private var fingerprintActions: [VerifyAction] {
        let key = secret.state.fingerprint
        guard !key.isEmpty else { return [] }
        guard isUnverified else { return [unmark(key)] }
        let match = VerifyAction(title: String(localized: "OwnVerify.match", defaultValue: "They match")) {
            run { try await secret.mark(key, verified: true) }
        }
        guard secret.phase == .keyChanged else { return [match] }
        return [match, VerifyAction(title: String(localized: "SecretChat.verify.keep", defaultValue: "Keep unverified"), kind: .secondary) { unverify(key) }]
    }

    private func unmark(_ key: String) -> VerifyAction {
        VerifyAction(title: String(localized: "SecretChat.verify.unmark", defaultValue: "Mark as not verified"), kind: .destructive) { unverify(key) }
    }

    private func unverify(_ key: String) {
        run {
            try await secret.mark(key, verified: false)
            dismiss()
        }
    }

    private func run(_ act: @escaping @MainActor () async throws -> Void) {
        work.run(error: SecretWords.error, act)
    }
}
