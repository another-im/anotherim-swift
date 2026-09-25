import SwiftUI
import WebKit

/// The runner's `WKWebView`, placed in SwiftUI; the runner owns and drives it.
struct WebxdcWebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
