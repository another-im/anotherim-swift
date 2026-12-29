import SwiftfulRouting
import SwiftUI
import WebKit

/// a running app over the whole screen: the cross, its name and who sent it, the app
struct WebxdcScreen: View {
    let router: AnyRouter
    @StateObject private var lease: WebxdcLease

    init(router: AnyRouter, runner: WebxdcRunner) {
        self.router = router
        _lease = StateObject(wrappedValue: WebxdcLease(runner: runner))
    }

    private var runner: WebxdcRunner { lease.runner }

    var body: some View {
        ZStack {
            SharedStyle.Colors.Background.light
                .ignoresSafeArea()
            if let webView = runner.webView {
                WebxdcWebView(webView: webView)
            }
        }
        .ignoresSafeArea(.keyboard)
        .kitBar(runner.app.name, subtitle: runner.sender) {
            KitCloseButton { runner.stop() }
        } trailing: {
            if let source = runner.sourceCode {
                Menu {
                    Button(String(localized: "Webxdc.source", defaultValue: "Source code…")) {
                        Task { await runner.openLink(source) }
                    }
                } label: {
                    KitBarGlyph(systemImage: "ellipsis")
                }
            }
        }
        .alert(runner.question?.title ?? "", isPresented: isAsked(runner.question?.id), presenting: runner.question) { question in
            if question.field != nil { TextField("", text: Bindable(runner).words) }
            // with nothing to say no to, ok is the way out: the system adds a cancel beside "close app" otherwise
            Button(question.yes, role: question.hasNo ? nil : .cancel) { runner.reply(question.field == nil ? "" : runner.words) }
            if question.hasNo { Button(role: .cancel) { runner.reply(nil) } label: { Text(.globalCancel) } }
            if question.offersClosing {
                Button(String(localized: "Webxdc.close", defaultValue: "Close app"), role: .destructive) { runner.stop() }
            }
        } message: { question in
            Text(verbatim: question.text)
        }
        .onChange(of: runner.notice) { _, notice in
            guard let notice else { return }
            router.showStatusToast(.warning(title: notice))
            runner.notice = nil
        }
        .onChange(of: runner.hasEnded, initial: true) { _, ended in
            if ended { router.dismissScreen() }
        }
    }

    /// the alert's own closing answers its question, never the one that came after it
    private func isAsked(_ id: UUID?) -> Binding<Bool> {
        Binding(
            get: { runner.question != nil },
            set: { if !$0, let id, runner.question?.id == id { runner.reply(nil) } }
        )
    }
}

/// the app ends with its screen, however that goes; a picker over the screen does not end it
private final class WebxdcLease: ObservableObject {
    let runner: WebxdcRunner

    init(runner: WebxdcRunner) {
        self.runner = runner
    }

    deinit {
        Task { @MainActor [runner] in runner.stop() }
    }
}

private struct WebxdcWebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context _: Context) -> WKWebView { webView }

    func updateUIView(_: WKWebView, context _: Context) {}
}
