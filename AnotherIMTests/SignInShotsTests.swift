import SwiftUI
import XCTest
@testable import AnotherIM

/// The rebuilt sign-in, lock and prompts drawn from fake state (`RebuildShotsCase`).
final class SignInShotsTests: RebuildShotsCase {
    override var area: String { "signin" }

    private func env() -> AppEnvironment {
        AppEnvironment.makeForTesting(transport: FakeTransport())
    }

    func testSignIn() throws {
        let env = env()
        try shootAll("signin", env: env) {
            NavigationStack { SignInScreen(model: SignInModel(env: env, context: .welcome, backup: true, brokerConfigured: true)) }
        }
        try shootAll("signin-add", env: env, large: false) {
            NavigationStack { SignInScreen(model: SignInModel(env: env, context: .addAccount, backup: false)) }
        }
        let password = SignInModel(env: env, context: .welcome)
        password.passwordMode = true
        password.address = "ann"
        try shootAll("signin-password", env: env, large: false) {
            NavigationStack { SignInScreen(model: password) }
        }
    }

    func testProviderAndRestore() throws {
        let env = env()
        let model = SignInModel(env: env, context: .welcome)
        model.otherServer = true
        model.serverText = "example.org"
        model.showsAdvanced = true
        try shootAll("provider", env: env) {
            NavigationStack { SignInProviderScreen(model: model) }
        }
        try shootAll("restore", env: env) {
            NavigationStack { SignInRestoreScreen(env: env) }
        }
        try shootAll("registration", env: env, large: false) {
            NavigationStack { RegistrationScreen(viewModel: RegistrationViewModel(appEnv: env), signIn: SignInModel(env: env, context: .welcome)) }
        }
    }

    func testLocks() throws {
        let env = env()
        try shootAll("lock-setup", env: env) {
            DeviceLockScreen(model: DeviceLockModel(mode: .setup, env: env), notices: env.storageNotices)
        }
        try shootAll("lock-unlock", env: env, large: false) {
            DeviceLockScreen(model: DeviceLockModel(mode: .unlock, env: env), notices: env.storageNotices)
        }
        try shootAll("pin", env: env) {
            PinCodeScreen(viewModel: PinCodeViewModel(mode: .unlock, env: env))
        }
        try shootAll("start", env: env, large: false) {
            StartScreen()
        }
    }

    func testPrompts() throws {
        let env = env()
        let certificate = UntrustedCertificate(.object([
            "account": "ann@example.org", "source": "xmpp", "host": "xmpp.example.org", "reason": "self_signed",
            "sha256": "AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89",
            "subject": "CN=xmpp.example.org", "issuer": "CN=xmpp.example.org", "notBefore": 1_760_000_000, "notAfter": 1_800_000_000,
            "changed": true, "previousSha256": "01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF"
        ]))
        try shootAll("certificate", env: env) {
            CertificatePromptSheet(certificate: certificate)
        }
        let prompt = OMEMOPrompt(
            kind: .newDevice(own: false),
            account: try! BareJID("me@example.org"), // swiftlint:disable:this force_try
            jid: "ann@example.org",
            device: 1_234_567,
            fingerprint: String(repeating: "0123456789abcdef", count: 4)
        )
        try shootAll("omemo-prompt", env: env) {
            OMEMOPromptSheet(prompt: prompt)
        }
    }
}
