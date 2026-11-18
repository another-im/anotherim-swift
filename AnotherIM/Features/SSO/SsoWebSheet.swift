import SwiftUI
import WebKit

/// The broker's sign-in page inside the app (`SsoWebSheet.qml`): a
/// `WKWebView` over `SsoLogin.authorizeURL`. The view watches its own
/// navigations and hands one that starts with the registered redirect to
/// `SsoLogin.handleCallback` before it loads, cancelling the navigation, so
/// the loopback listener's page is never drawn. Cancel is `SsoLogin.cancel()`.
struct SsoWebSheet: View {
    @ObservedObject private var login: SsoLogin
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true
    @State private var loadError: String?

    init(login: SsoLogin) {
        self.login = login
    }

    var body: some View {
        VStack(spacing: 0) {
            if let loadError {
                VStack(spacing: SharedStyle.Spacing.default) {
                    Text(loadError)
                        .font(SharedStyle.Fonts.callout)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .multilineTextAlignment(.center)
                    if let url = login.authorizeURL {
                        Text(url.absoluteString)
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .textSelection(.enabled)
                    }
                }
                .padding(SharedStyle.Padding.default)
                Spacer()
            } else if let url = login.authorizeURL, let redirect = login.redirectURL {
                SsoWebView(
                    url: url,
                    redirectPrefix: redirect.absoluteString,
                    onRedirect: { hit in
                        _ = login.handleCallback(hit)
                    },
                    onLoading: { loading in
                        isLoading = loading
                    },
                    onFailure: { message in
                        loadError = message
                    }
                )
            } else {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
        .overlay(alignment: .top) {
            if isLoading, loadError == nil, login.authorizeURL != nil {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(SharedStyle.Colors.Elements.active)
            }
        }
        .sharedTopBar(
            title: String(localized: "Sso.web.title", defaultValue: "Sign in"),
            subtitle: login.authorizeURL?.host,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "xmark"),
                    action: {
                        login.cancel()
                        dismiss()
                    }
                )
            }
        )
        .sharedTopBarOverWindow()
        .background(
            SharedStyle.Colors.Background.light
                .ignoresSafeArea()
        )
        .interactiveDismissDisabled(login.stage == .exchanging)
        .onChange(of: login.stage) { _, stage in
            // The redirect was handled (or the sign-in failed): the page has
            // nothing more to show.
            if stage != .browser {
                dismiss()
            }
        }
    }
}

// MARK: - The web view

private struct SsoWebView: UIViewRepresentable {
    let url: URL
    let redirectPrefix: String
    let onRedirect: @MainActor (URL) -> Void
    let onLoading: @MainActor (Bool) -> Void
    let onFailure: @MainActor (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // The sign-in is one visit: nothing of it is kept in the app's
        // shared store, so the next sign-in starts from the chooser again.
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
            if let target = navigationAction.request.url,
               target.absoluteString.hasPrefix(parent.redirectPrefix) {
                // Ours: handled here, never loaded, so the listener's page is
                // not drawn and the code is not left in a page history.
                decisionHandler(.cancel)
                parent.onRedirect(target)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_: WKWebView, didStartProvisionalNavigation _: WKNavigation?) {
            parent.onLoading(true)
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
            // The cancelled redirect and a user-cancelled load are not failures.
            if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
            if nsError.domain == "WebKitErrorDomain", nsError.code == 102 { return } // frame load interrupted
            parent.onFailure(error.localizedDescription)
        }
    }
}
