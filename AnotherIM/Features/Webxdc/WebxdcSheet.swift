import SwiftUI
import UniformTypeIdentifiers

/// A running WebXDC app, full screen: the app's name and its `document ·
/// summary` line in the top bar, Close on the left, the `WKWebView` below
/// (TACKY-MIGRATION.md §8.4). Presented by `WebxdcCardView` as a
/// `fullScreenCover`; runs `WebxdcRunner` and shows what it asks for -- a
/// link out, a file picker, the page's `alert()`/`confirm()`.
///
/// `onSendToChat` receives what the app's `sendToChat` produced -- the file
/// written beside the app (`nil` for text alone) and the text -- and the
/// sheet closes, as the spec has it; the chat screen puts them in its
/// composer. Without a handler the request is logged and dropped.
struct WebxdcSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var runner: WebxdcRunner

    private var sendToChatHandler: ((URL?, String) -> Void)?

    init(env: AppEnvironment, owner: BareJID, chat: BareJID, message: TackyMessage, attachment: TackyAttachment, fileURL: URL) {
        _runner = StateObject(wrappedValue: WebxdcRunner(
            env: env,
            owner: owner,
            chat: chat,
            message: message,
            attachment: attachment,
            fileURL: fileURL
        ))
    }

    /// The composer's hook for the app's `sendToChat`.
    func onSendToChat(_ handler: @escaping (URL?, String) -> Void) -> WebxdcSheet {
        var copy = self
        copy.sendToChatHandler = handler
        return copy
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SharedStyle.Colors.Background.light)
            .sharedTopBar(
                title: runner.name,
                subtitle: stateLine.isEmpty ? nil : stateLine,
                showsSeparator: true,
                leading: {
                    SharedTopBarButton(
                        image: Image(systemName: "xmark"),
                        action: {
                            dismiss()
                        }
                    )
                    .accessibilityLabel(String(localized: "Webxdc.sheet.close", defaultValue: "Close"))
                },
                trailing: {
                    if let icon = runner.icon {
                        Image(uiImage: icon)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 32, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            )
            .task {
                runner.onSendToChat = { fileURL, text in
                    sendToChatHandler?(fileURL, text)
                    dismiss()
                }
                await runner.start()
            }
            .onDisappear {
                runner.stop()
            }
            .alert(
                String(localized: "Webxdc.link.title", defaultValue: "Open this link?"),
                isPresented: Binding(
                    get: { runner.externalLink != nil },
                    set: { if !$0 { runner.externalLink = nil } }
                ),
                presenting: runner.externalLink
            ) { url in
                Button(String(localized: "Webxdc.link.open", defaultValue: "Open")) {
                    openURL(url)
                }
                Button(String(localized: "Webxdc.link.cancel", defaultValue: "Cancel"), role: .cancel) {}
            } message: { url in
                Text(url.absoluteString)
            }
            .alert(
                runner.name,
                isPresented: Binding(
                    get: { runner.dialog != nil },
                    set: { if !$0 { runner.dialogDismissed() } }
                ),
                presenting: runner.dialog
            ) { dialog in
                Button(String(localized: "Webxdc.dialog.ok", defaultValue: "OK")) {
                    runner.answerDialog(true)
                }
                if dialog.isConfirm {
                    Button(String(localized: "Webxdc.dialog.cancel", defaultValue: "Cancel"), role: .cancel) {
                        runner.answerDialog(false)
                    }
                }
            } message: { dialog in
                Text(dialog.message)
            }
            .fileImporter(
                isPresented: Binding(
                    get: { runner.importRequest != nil },
                    set: { if !$0 { runner.importDismissed() } }
                ),
                allowedContentTypes: runner.importRequest?.contentTypes ?? [.item],
                allowsMultipleSelection: runner.importRequest?.multiple ?? false
            ) { result in
                runner.completeImport(result)
            }
    }

    private var stateLine: String {
        WebxdcStateLine.join(document: runner.document, summary: runner.summary)
    }

    @ViewBuilder
    private var content: some View {
        switch runner.phase {
        case .preparing:
            VStack(spacing: SharedStyle.Spacing.default) {
                ProgressView()
                    .controlSize(.large)
                Text(String(localized: "Webxdc.sheet.preparing", defaultValue: "Preparing the app…"))
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .running:
            WebxdcWebView(webView: runner.webView)
                .ignoresSafeArea(.keyboard, edges: .bottom)

        case .failed(let message):
            VStack(spacing: SharedStyle.Spacing.big) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(SharedStyle.Colors.Status.orange)
                Text(String(localized: "Webxdc.sheet.failed", defaultValue: "The app could not be started."))
                    .font(SharedStyle.Fonts.body2semibold)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                Text(message)
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
                Button(String(localized: "Webxdc.sheet.retry", defaultValue: "Try again")) {
                    Task {
                        await runner.start()
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(SharedStyle.Padding.default)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The `document · summary` line a card and the sheet show, with an empty
/// half left out.
enum WebxdcStateLine {
    static func join(document: String, summary: String) -> String {
        switch (document.isEmpty, summary.isEmpty) {
        case (false, false): return document + " · " + summary
        case (false, true): return document
        case (true, false): return summary
        case (true, true): return ""
        }
    }
}
