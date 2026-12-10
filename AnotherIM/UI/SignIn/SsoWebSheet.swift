import SwiftUI
import WebKit

/// The broker's sign-in page inside the app: a web view over `SsoLogin.authorizeURL` under the sheet's bar, the
/// host of the page shown under the title, a thin bar while it loads. A navigation to the registered redirect is handed to
/// `SsoLogin.handleCallback` and never loaded. The cross cancels the sign-in.
struct SsoWebSheet: View {
    @ObservedObject private var login: SsoLogin
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var shownHost: String?

    init(login: SsoLogin) {
        self.login = login
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                if isLoading, loadError == nil, login.authorizeURL != nil {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(SharedStyle.Colors.Elements.active)
                }
            }
            .background(Color(.systemBackground).ignoresSafeArea())
            .kitSheetBar(
                String(localized: "Sso.web.title", defaultValue: "Sign in"),
                subtitle: shownHost ?? login.authorizeURL?.host,
                close: {
                    login.cancel()
                    dismiss()
                }
            )
            .interactiveDismissDisabled(login.stage == .exchanging)
            .onChange(of: login.stage) { _, stage in
                // the redirect was handled, or the sign-in failed: the page has nothing more to show
                if stage != .browser {
                    dismiss()
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let loadError {
            VStack(spacing: SharedStyle.Space.x12) {
                SignInProblem(text: loadError)
                if let url = login.authorizeURL {
                    Text(url.absoluteString)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .textSelection(.enabled)
                }
                Spacer()
            }
            .padding(SharedStyle.Space.x16)
        } else if let url = login.authorizeURL, let redirect = login.redirectURL {
            SsoWebView(
                url: url,
                redirectPrefix: redirect.absoluteString,
                onRedirect: { hit in
                    _ = login.handleCallback(hit)
                },
                onLoading: { isLoading = $0 },
                onCommit: { shownHost = $0 ?? "" },
                onFailure: { loadError = $0 }
            )
        } else {
            ProgressView()
        }
    }
}

private struct SsoWebView: UIViewRepresentable {
    let url: URL
    let redirectPrefix: String
    let onRedirect: @MainActor (URL) -> Void
    let onLoading: @MainActor (Bool) -> Void
    let onCommit: @MainActor (String?) -> Void
    let onFailure: @MainActor (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // one visit: nothing kept in the shared store, the next sign-in starts from the chooser again
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: SsoWebView

        init(parent: SsoWebView) {
            self.parent = parent
        }

        func webView(
            _: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            if let target = navigationAction.request.url, target.absoluteString.hasPrefix(parent.redirectPrefix) {
                // ours: never loaded, so the listener's page is not drawn and the code stays out of a history
                decisionHandler(.cancel)
                parent.onRedirect(target)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_: WKWebView, didStartProvisionalNavigation _: WKNavigation?) {
            parent.onLoading(true)
        }

        func webView(_ webView: WKWebView, didCommit _: WKNavigation?) {
            parent.onCommit(webView.url?.host)
        }

        func webView(_: WKWebView, didFinish _: WKNavigation?) {
            parent.onLoading(false)
        }

        func webView(_: WKWebView, didFail _: WKNavigation?, withError error: any Error) {
            report(error)
        }

        func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation?, withError error: any Error) {
            report(error)
        }

        private func report(_ error: any Error) {
            parent.onLoading(false)
            let nsError = error as NSError
            // the cancelled redirect and an interrupted frame load are not failures
            if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
            if nsError.domain == "WebKitErrorDomain", nsError.code == 102 { return }
            parent.onFailure(error.localizedDescription)
        }
    }
}
