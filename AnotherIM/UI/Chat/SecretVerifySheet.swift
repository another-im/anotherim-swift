import SwiftUI

/// Verify {name}: a question only they can answer, or both fingerprints compared (anotherim-js secret-chats.ts)
struct SecretVerifySheet: View {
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
    @State private var ownKey = ""
    @State private var busy = false
    @State private var error: String?

    init(secret: SecretSession, name: String) {
        self.secret = secret
        self.name = name
        _way = State(initialValue: secret.phase == .keyChanged ? .fingerprints : .question)
    }

    private var isEncrypted: Bool { secret.phase == .keyChanged || secret.takesWords }
    private var isAsked: Bool {
        if case .asked = secret.check { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            KitForm {
                if !isEncrypted {
                    note(String(localized: "SecretChat.verify.notEncrypted", defaultValue: "The secret chat is not encrypted now"))
                } else {
                    Section {
                        Picker(String(localized: "OwnVerify.way", defaultValue: "How to compare"), selection: $way) {
                            Text(String(localized: "SecretChat.verify.question", defaultValue: "Question")).tag(Way.question)
                            Text(String(localized: "SecretChat.verify.fingerprints", defaultValue: "Fingerprints")).tag(Way.fingerprints)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                    switch way {
                    case .question: questionWay
                    case .fingerprints: fingerprintWay
                    }
                }
                if let error {
                    Section { KitFormError(text: error) }
                }
            }
            .kitSheetFormBar(
                String(localized: "SecretChat.verify.title", defaultValue: "Verify \(name)"),
                cancelTitle: String(localized: "OwnVerify.close", defaultValue: "Close")
            ) { dismiss() }
        }
        .onChange(of: isAsked) { _, asked in
            if asked { way = .question }
        }
        .onChange(of: secret.check) { _, _ in answer = "" }
        .task {
            ownKey = await (try? env.api().otrOwnFingerprint(secret.owner.rawValue)) ?? ""
        }
        .onDisappear {
            if [.succeeded, .failed, .aborted].contains(secret.check) { secret.closeCheck() }
        }
    }

    // MARK: The question

    @ViewBuilder private var questionWay: some View {
        switch secret.check {
        case .none: asking

        case .asked(let question): asked(question)

        case .running:
            KitSection {
                HStack(spacing: SharedStyle.Space.x12) {
                    ProgressView()
                    Text(String(localized: "SecretChat.verify.running", defaultValue: "Waiting for \(name)’s answer…"))
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .accessibilityElement(children: .combine)
                KitActionRow(title: String(localized: .globalCancel), role: .destructive) { abort() }
            }

        case .succeeded:
            outcome("checkmark.shield.fill", SharedStyle.Colors.Status.green, SecretWords.verified(name))

        case .failed:
            outcome("xmark.shield.fill", SharedStyle.Colors.Status.red, SecretWords.mismatch, note: String(
                localized: "SecretChat.verify.failed.note", defaultValue: "It may not be \(name), or it was typed differently"
            ))
            again

        case .aborted:
            outcome("xmark.shield.fill", SharedStyle.Colors.Text.sub, SecretWords.cancelled)
            again
        }
    }

    @ViewBuilder private var asking: some View {
        KitSection(note: String(
            localized: "SecretChat.verify.note", defaultValue: "Ask what only \(name) can answer, or agree on a secret elsewhere. Neither sees the other’s answer"
        )) {
            field(String(localized: "SecretChat.verify.question.field", defaultValue: "Question (optional)"), $question)
            field(
                question.isEmpty
                    ? String(localized: "SecretChat.verify.secret.field", defaultValue: "Shared secret")
                    : String(localized: "SecretChat.verify.answer.field", defaultValue: "Answer"),
                $answer
            )
        }
        KitSection {
            KitActionRow(title: String(localized: "SecretChat.verify.ask", defaultValue: "Verify"), isWorking: busy) {
                run { try await $0.otrSmpStart($1, jid: $2, secret: trimmed(answer), question: trimmed(question)) }
            }
            .disabled(trimmed(answer).isEmpty)
        }
    }

    @ViewBuilder private func asked(_ question: String) -> some View {
        KitSection(
            title: question.isEmpty ? nil : String(localized: "SecretChat.verify.asks", defaultValue: "\(name) asks"),
            note: question.isEmpty
                ? String(localized: "SecretChat.verify.asks.secret", defaultValue: "\(name) wants to compare a secret you both know. Type it exactly as you agreed")
                : nil
        ) {
            if !question.isEmpty {
                Text(question)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            field(String(localized: "SecretChat.verify.yourAnswer", defaultValue: "Your answer"), $answer)
        }
        KitSection {
            KitActionRow(title: SecretWords.answer, isWorking: busy) {
                run { try await $0.otrSmpRespond($1, jid: $2, secret: trimmed(answer)) }
            }
            .disabled(trimmed(answer).isEmpty)
            KitActionRow(title: SecretWords.decline, role: .destructive) { abort() }
        }
    }

    /// both sides must type the same: nothing is corrected or capitalised
    private func field(_ title: String, _ text: Binding<String>) -> some View {
        TextField(title, text: text)
            .font(SharedStyle.Fonts.body)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    private var again: some View {
        KitSection {
            KitActionRow(title: SecretWords.tryAgain) { secret.closeCheck() }
        }
    }

    private func outcome(_ systemImage: String, _ tint: Color, _ title: String, note: String? = nil) -> some View {
        Section {
            OwnVerifyOutcome(systemImage: systemImage, tint: tint, title: title, note: note)
        }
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
            KitSection(
                title: String(localized: "Omemo.devices.thisDevice", defaultValue: "This device"),
                note: String(localized: "SecretChat.verify.compare", defaultValue: "Compare both with what \(name) sees, in a call or in person")
            ) {
                SharedOMEMOKeyGroups(fingerprint: ownKey)
            }
            KitSection {
                if secret.state.trust == .untrusted || secret.phase == .keyChanged {
                    KitActionRow(title: String(localized: "OwnVerify.match", defaultValue: "They match"), isWorking: busy) { verify(key, true) }
                } else {
                    KitActionRow(title: String(localized: "SecretChat.verify.unmark", defaultValue: "Mark as not verified"), role: .destructive) { verify(key, false) }
                }
                if secret.phase == .keyChanged {
                    KitActionRow(title: String(localized: "SecretChat.verify.keep", defaultValue: "Keep unverified")) { verify(key, false) }
                }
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

    // MARK: Acts

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func abort() {
        run { try await $0.otrSmpAbort($1, jid: $2) }
    }

    private func verify(_ key: String, _ verified: Bool) {
        run {
            try await $0.otrVerify($1, jid: $2, fingerprint: key, verified: verified)
            dismiss()
        }
    }

    private func run(_ work: @escaping @MainActor (TackyAPI, String, String) async throws -> Void) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await work(env.api(), secret.owner.rawValue, secret.chat)
            } catch {
                self.error = SecretWords.error(error)
            }
        }
    }
}
