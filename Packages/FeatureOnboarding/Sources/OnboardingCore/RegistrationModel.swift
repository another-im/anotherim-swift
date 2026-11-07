import AnotherFormat
import AnotherModels
import Foundation
import Observation

/// Creating an account (XEP-0077) the way anotherim-js does: ask the
/// server for its form as soon as the server is chosen, keep the answers
/// across a retry, a repeat-password field after the password, a picture
/// or a proof of work, and once created, sign in with the answers.
@MainActor
@Observable
public final class RegistrationModel {
    public enum State: Equatable, Sendable {
        case idle
        case asking
        case ready
        case submitting
        case registered
        case failed(String)
    }

    public enum Problem: Equatable, Sendable {
        case missing([String])
        case mismatch
        case noUsername
    }

    /// The field anotherim-js inserts after the password.
    public static let repeatVariable = "password-repeat"

    public var server = ServerChoice()
    public private(set) var state = State.idle
    public private(set) var form: DataForm?
    public private(set) var challenges: [String] = []
    public private(set) var challenge = ""
    public var answers: [String: [String]] = [:]
    public var problem: Problem?
    /// The account and password once the server has made it.
    public private(set) var created: (jid: String, password: String)?

    private let client: OnboardingClient
    private let token = "another-im-swift-\(UUID().uuidString.prefix(8).lowercased())"
    private var listening: Task<Void, Never>?

    public init(client: OnboardingClient) {
        self.client = client
    }

    /// What to show and ask: no hidden fields, the repeat after the password.
    public var fields: [FormField] {
        guard let form else { return [] }
        var out: [FormField] = []
        for field in form.fields where field.kind != .hidden {
            out.append(field)
            if field.variable == "password" {
                out.append(FormField(variable: Self.repeatVariable, kind: .textPrivate, label: "Repeat password", required: true))
            }
        }
        return out
    }

    public var usesProofOfWork: Bool { challenge == "pow" }
    public var offersBoth: Bool { challenges.contains("pow") && challenges.contains("captcha") }

    /// The labels of the required fields still unanswered: a box ticked, a text not blank.
    public var missing: [String] {
        fields.filter { field in
            guard field.required, field.kind != .fixed else { return false }
            let values = answers[field.variable] ?? []
            if field.kind == .boolean { return !(values.first == "1" || values.first == "true") }
            return !values.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
        .map { $0.label.isEmpty ? $0.variable : $0.label }
    }

    /// Ask the server for its form; a server name that will not do is a failure.
    public func ask() async {
        guard AddressTarget.isServer(server.domain) else {
            state = .failed("That is not a server name.")
            return
        }
        listen()
        form = nil
        state = .asking
        await client.registerStart(token, server)
    }

    /// Again, keeping what was typed.
    public func retry() async {
        listen()
        state = .asking
        await client.registerStart(token, server)
    }

    public func setChallenge(_ which: String) async {
        challenge = which
        await client.registerChallenge(token, which)
    }

    public func submit() async {
        let missing = missing
        guard missing.isEmpty else {
            problem = .missing(missing)
            return
        }
        guard answers["password"] == answers[Self.repeatVariable] else {
            problem = .mismatch
            return
        }
        guard let form else { return }
        problem = nil
        state = .submitting
        // What the person answers, never a hidden or fixed field, as
        // anotherim-js sends it: libtacky keeps the latest form's own values
        // for those (a CAPTCHA's `challenge` and `sid`), and it solves the
        // proof of work only when `SHA-256`, which it hands out as hidden,
        // is not among the values; sent empty, the server refuses it as
        // "The CAPTCHA verification has failed".
        var values: [String: [String]] = [:]
        for field in form.fields where field.kind != .fixed && field.kind != .hidden {
            values[field.variable] = answers[field.variable] ?? []
        }
        await client.registerSubmit(token, values)
    }

    public func cancel() async {
        listening?.cancel()
        listening = nil
        await client.registerCancel(token)
    }

    // MARK: Events

    private func listen() {
        guard listening == nil else { return }
        let events = client.registerEvents(token)
        listening = Task { [weak self] in
            // An event already in the stream when `cancel()` came is the
            // cancelled session's: its form is not asked for.
            for await event in events where !Task.isCancelled {
                await self?.handle(event)
            }
        }
    }

    func handle(_ event: RegistrationEvent) async {
        switch event {
        case .form(let challenges, let challenge):
            self.challenges = challenges
            self.challenge = challenge
            do {
                let fetched = try await client.registerForm(token)
                // What the person typed wins over the server's prefill.
                for field in fetched.fields where field.kind != .hidden && answers[field.variable] == nil && !field.values.isEmpty {
                    answers[field.variable] = field.values
                }
                form = fetched
                state = .ready
            } catch {
                state = .failed(error.localizedDescription)
            }

        case .media(let variable):
            let index = form?.fields.firstIndex { $0.variable == variable }
            guard let index, let data = try? await client.registerMedia(token, variable) else { return }
            form?.fields[index].media = data
            // A new picture: what was typed answered the old one.
            answers[variable] = nil

        case .success:
            state = .registered
            guard let username = answers["username"]?.first, !username.isEmpty else {
                problem = .noUsername
                return
            }
            let jid = username.contains("@") ? username : "\(username)@\(server.domain)"
            created = (jid, answers["password"]?.first ?? "")

        case .failure(let message):
            state = .failed(message)
        }
    }
}
