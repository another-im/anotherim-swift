import AuthenticationServices
import Foundation
import UIKit

/// Signing in on the server's own page (OAuth), the sign-in screen's default
/// way in, as anotherim-js has it (`state/oauth-signin.ts`): the address
/// here, the password on the provider's page in the browser. libtacky does
/// the protocol (`account oauth_begin`: XEP-0493's code flow, ejabberd's own
/// page and X-OAUTH2; `oauth_finish` with the URL the browser came back
/// to, which adds and enables the account). The way back is the apps'
/// private scheme, `im.another.messenger:/oauth`, as on Android.
@MainActor
final class OAuthSignIn: ObservableObject {
    enum Stage: Equatable {
        case idle
        /// `oauth_begin` is out.
        case asking
        /// The provider's page is open.
        case browser
        /// The page came back: `oauth_finish` and the first connect.
        case finishing
        case done(BareJID)
        case error(String)
        /// The server has no sign-in page of its own: the password instead.
        case unsupported(String)
    }

    /// The redirect anotherim-server's OAuth guard allows for the apps.
    static let redirectScheme = "im.another.messenger"
    static let redirect = "\(redirectScheme):/oauth"

    /// What the sign-in needs: the page for an address, the sign-in from the
    /// URL it came back to, and a browser that shows the page and answers
    /// that URL (nil when the user closed it).
    struct Host {
        var begin: @MainActor (BareJID, String) async throws -> URL
        var finish: @MainActor (BareJID, URL) async throws -> BareJID
        var browse: @MainActor (URL) async throws -> URL?
    }

    @Published private(set) var stage = Stage.idle {
        didSet { onStage?(stage) }
    }

    /// Told each stage once it is set (`$stage` tells before).
    var onStage: (@MainActor (Stage) -> Void)?
    private(set) var account: BareJID?
    private let host: Host
    private var run = 0

    init(host: Host) {
        self.host = host
    }

    var isBusy: Bool {
        switch stage {
        case .asking, .browser, .finishing: true
        default: false
        }
    }

    func start(_ jid: BareJID) async {
        run += 1
        let current = run
        account = jid
        stage = .asking
        do {
            let page = try await host.begin(jid, Self.redirect)
            guard current == run else { return }
            stage = .browser
            let back = try await host.browse(page)
            guard current == run else { return }
            // Nothing came back: the page was closed.
            guard let back else {
                stage = .idle
                return
            }
            stage = .finishing
            let added = try await host.finish(jid, back)
            guard current == run else { return }
            stage = .done(added)
        } catch {
            guard current == run else { return }
            let text = SignInModel.message(for: error)
            stage = stage == .asking && Self.unsupported(text) ? .unsupported(text) : .error(text)
        }
    }

    func cancel() {
        run += 1
        stage = .idle
    }

    /// Whether an `oauth_begin` refusal says the server has no OAuth sign-in
    /// ("offers neither OAUTHBEARER nor X-OAUTH2", no page, no client
    /// registration), as against one that could not be reached: the first
    /// offers the password instead (anotherim-js `oauthUnsupported`).
    nonisolated static func unsupported(_ error: String) -> Bool {
        error.range(of: "OAUTHBEARER|X-OAUTH2|registers no clients|metadata|page was not found", options: [.regularExpression, .caseInsensitive]) != nil
    }
}

extension OAuthSignIn.Host {
    /// The backend for the protocol, `ASWebAuthenticationSession` for the page.
    static func live(_ env: AppEnvironment) -> Self {
        Self(
            begin: { jid, redirect in try await env.oauthBegin(jid, redirect: redirect) },
            finish: { jid, url in try await env.loginWithOAuth(jid, callback: url) },
            browse: { url in try await OAuthBrowser().open(url) }
        )
    }
}

/// The provider's page in the system's web authentication sheet, which ends
/// at the apps' scheme. It shares the browser's cookies, so a provider the
/// user is signed in to in Safari asks nothing again.
@MainActor
private final class OAuthBrowser: NSObject, ASWebAuthenticationPresentationContextProviding {
    /// Held while the page is open: the sheet goes with its session.
    private var session: ASWebAuthenticationSession?

    func open(_ url: URL) async throws -> URL? {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callback: .customScheme(OAuthSignIn.redirectScheme)
            ) { back, error in
                if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(returning: nil)
                } else if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: back)
                }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() {
                continuation.resume(throwing: XMPPError(.backend, String(localized: "Login.oauth.noBrowser", defaultValue: "The sign-in page could not be opened.")))
            }
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
        }
    }
}
