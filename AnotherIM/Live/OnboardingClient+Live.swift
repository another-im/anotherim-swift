import AnotherFormat
import AnotherModels
import Foundation

extension OnboardingClient {
    /// Signing in and up as anotherim-js does it, over the backend's API and
    /// events: `account add` and `enable`, then the account's connection is
    /// followed until it connects or fails (`waiting` is no failure; the
    /// timeout, and whether an account is already here, are `SignInModel`'s).
    @MainActor
    static func live(_ env: AppEnvironment) -> OnboardingClient {
        func api() throws -> TackyAPI { try env.api() }

        /// The last form fetched per token: its field kinds say which answers go as lists.
        final class Forms: @unchecked Sendable {
            var kinds: [String: [String: FormField.Kind]] = [:]
        }
        let forms = Forms()

        return OnboardingClient(
            accounts: {
                do {
                    return try await env.reloadAccounts().map { record in
                        Account(jid: record.bareJID.rawValue, name: record.bareJID.localpart ?? record.bareJID.rawValue, connection: record.enabled ? .offline : .disabled)
                    }
                } catch {
                    throw XMPPError.from(error)
                }
            },
            enable: { jid in
                do { try await env.setAccountEnabled(true, for: BareJID(jid)) } catch { throw XMPPError.from(error) }
            },
            signIn: { jid, password, server in
                follow(env, jid) {
                    guard let api = try? api() else { return }
                    await api.accountAdd(
                        jid,
                        password: password,
                        host: server.host.isEmpty ? nil : server.host,
                        port: server.port,
                        tls: server.directTLS ? "direct" : nil,
                        websocketURL: server.websocketURL.isEmpty ? nil : server.websocketURL
                    )
                    await api.accountEnable(jid)
                }
            },
            watch: { jid in follow(env, jid) {} },
            remove: { jid in
                if let record = try? await env.reloadAccounts().first(where: { $0.bareJID.rawValue == jid.lowercased() }) {
                    try? await env.removeAccountLocally(record)
                } else {
                    await (try? api())?.accountRemove(jid)
                }
            },
            finish: { jid in
                if let bare = try? BareJID(jid) { await env.accountSignedIn(bare) }
            },
            oauthBegin: { jid, redirect in
                do { return try await api().accountOAuthBegin(jid, redirect: redirect) } catch { throw XMPPError.from(error) }
            },
            oauthFinish: { jid, url in
                do { return try await api().accountOAuthFinish(jid, url: url.absoluteString) } catch { throw XMPPError.from(error) }
            },
            signInWithLink: { uri in
                do {
                    let api = try api()
                    let jid = try await api.accountAddFromUri(uri)
                    await api.accountEnable(jid)
                    return jid
                } catch {
                    throw XMPPError.from(error)
                }
            },
            registerStart: { token, server in
                await (try? api())?.registerConnect(token: token, host: server.domain, url: server.websocketURL.isEmpty ? nil : server.websocketURL)
            },
            registerEvents: { token in
                AsyncStream { continuation in
                    let task = Task { @MainActor in
                        guard let runtime = try? env.xmppRuntime() else { return continuation.finish() }
                        for await event in await runtime.events() {
                            switch event.kind {
                            case .registerForm(token, let challenges, let challenge):
                                env.logger.log("[register]", .info, "form", ["challenges": challenges.joined(separator: " "), "challenge": challenge])
                                continuation.yield(.form(challenges: challenges, challenge: challenge))

                            case .registerMediaReady(token, let variable): continuation.yield(.media(variable: variable))
                            case .registerSuccess(token): continuation.yield(.success)
                            case .registerError(token, let message): continuation.yield(.failure(message))
                            default: break
                            }
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            registerForm: { token in
                let wire = try await api().registerForm(token: token)
                let fields = wire.fields.map { field in
                    FormField(
                        variable: field.variable,
                        kind: FormField.Kind(field.type),
                        label: field.label,
                        description: field.description,
                        required: field.required,
                        values: field.values,
                        options: field.options.map { FormField.Option(label: $0.label, value: $0.value) }
                    )
                }
                forms.kinds[token] = Dictionary(fields.map { ($0.variable, $0.kind) }, uniquingKeysWith: { first, _ in first })
                return AnotherFormat.DataForm(title: wire.title, instructions: wire.instructions, fields: fields)
            },
            registerMedia: { token, variable in try await api().registerMedia(token: token, variable: variable) },
            registerSubmit: { token, values in
                let kinds = forms.kinds[token] ?? [:]
                var wire: [String: JSONValue] = [:]
                for (variable, answers) in values {
                    wire[variable] = kinds[variable]?.isMulti == true ? .array(answers.map(JSONValue.string)) : .string(answers.first ?? "")
                }
                await (try? api())?.registerSubmit(token: token, values: wire)
            },
            registerChallenge: { token, challenge in await (try? api())?.registerSetChallenge(token: token, challenge: challenge) },
            registerCancel: { token in await (try? api())?.registerCancel(token: token) },
            version: {
                "another.im \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")"
            }
        )
    }

    /// The account's connection, from before anything is sent.
    @MainActor
    private static func follow(_ env: AppEnvironment, _ jid: String, then start: @escaping @MainActor () async -> Void) -> AsyncStream<SignInProgress> {
        AsyncStream { continuation in
            let task = Task { @MainActor in
                guard let runtime = try? env.xmppRuntime() else {
                    continuation.yield(.connectionFailed)
                    return continuation.finish()
                }
                let events = await runtime.events()
                await start()
                // Ready before anyone listened (an OAuth or link account, enabled
                // before `watch`): no new `ready` comes for it.
                if let bare = try? BareJID(jid), await runtime.state(for: bare) == .ready {
                    continuation.yield(.connected)
                    return continuation.finish()
                }
                for await event in events where event.account?.rawValue == jid.lowercased() {
                    switch event.kind {
                    case .connectionState(.ready):
                        continuation.yield(.connected)
                        return continuation.finish()

                    case .connectionState(let state):
                        continuation.yield(.state(state.wireWord))

                    case .authError:
                        continuation.yield(.authFailed)
                        return continuation.finish()

                    // ponytail: told apart by libtacky's words ("STARTTLS: no <proceed/>
                    // within 10s", "… timed out"); a code on ConnError would be sturdier.
                    case .connError(let message):
                        let silent = message.contains(" within ") || message.localizedCaseInsensitiveContains("timed out")
                            || message.localizedCaseInsensitiveContains("timeout")
                        continuation.yield(silent ? .notResponding : .connectionFailed)
                        return continuation.finish()

                    default:
                        break
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension XMPPConnectionState {
    /// The wire's ConnState word, which the sign-in shows while it runs.
    var wireWord: String {
        switch self {
        case .stopped: "disconnected"
        case .connecting: "connecting"
        case .authenticating: "authenticating"
        case .synchronizing: "binding"
        case .ready: "connected"
        case .suspended: "offline"
        case .reconnecting: "waiting"
        case .failed: "conn-error"
        }
    }
}
