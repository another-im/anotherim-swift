import SwiftUI
import UIKit

/// A WebXDC attachment in a bubble (TACKY-MIGRATION.md §8.4, the Qt
/// client's `appCard`): the app's icon once the file is here (`webxdc info`),
/// else a glyph of the extension; the name; the instance's `document ·
/// summary` line, live from `webxdc Update`; and Start, which fetches the
/// file when it is not here yet and then opens `WebxdcSheet`.
///
/// The bytes come from `AttachmentService`: `state(of:account:)` says
/// whether the file is loaded, `fetch` brings it, `events()` reports when
/// a fetch (ours or an automatic one) lands.
struct WebxdcCardView: View {
    @EnvironmentObject private var env: AppEnvironment

    let attachment: TackyAttachment
    let message: TackyMessage
    let owner: BareJID
    let chat: BareJID

    private var sendToChatHandler: ((URL?, String) -> Void)?

    @State private var fileURL: URL?
    @State private var info: WebxdcInfo?
    @State private var icon: UIImage?
    @State private var document: String
    @State private var summary: String
    @State private var isFetching = false
    @State private var launch: WebxdcLaunch?
    @State private var errorMessage: String?

    init(attachment: TackyAttachment, message: TackyMessage, owner: BareJID, chat: BareJID) {
        self.attachment = attachment
        self.message = message
        self.owner = owner
        self.chat = chat
        _document = State(initialValue: attachment.document)
        _summary = State(initialValue: attachment.summary)
    }

    /// The composer's hook for the app's `sendToChat`, passed on to the sheet.
    func onSendToChat(_ handler: @escaping (URL?, String) -> Void) -> WebxdcCardView {
        var copy = self
        copy.sendToChatHandler = handler
        return copy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
            HStack(alignment: .center, spacing: SharedStyle.Spacing.default) {
                iconView
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(SharedStyle.Fonts.body2semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(stateLine.isEmpty ? String(localized: "Webxdc.card.kind", defaultValue: "App") : stateLine)
                        .font(SharedStyle.Fonts.body4)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }

            Button {
                start()
            } label: {
                HStack(spacing: SharedStyle.Spacing.medium) {
                    if isFetching {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: fileURL == nil ? "arrow.down.circle" : "play.fill")
                    }
                    Text(startTitle)
                }
            }
            .buttonStyle(MicroButtonStyle())
            .disabled(isFetching)
            .accessibilityLabel(startTitle)

            if let errorMessage {
                Text(errorMessage)
                    .font(SharedStyle.Fonts.sub1)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
                    .lineLimit(3)
            }
        }
        .padding(SharedStyle.Padding.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                .fill(SharedStyle.Colors.Elements.inactive.opacity(0.18))
        }
        .task(id: attachment.url) {
            await loadState()
            await followAttachmentEvents()
        }
        .task(id: attachment.webxdc) {
            await followUpdates()
        }
        .fullScreenCover(item: $launch) { launch in
            WebxdcSheet(
                env: env,
                owner: owner,
                chat: chat,
                message: message,
                attachment: attachment,
                fileURL: launch.fileURL
            )
            .onSendToChat { fileURL, text in
                sendToChatHandler?(fileURL, text)
            }
        }
    }

    // MARK: - Pieces

    private var title: String {
        if let info, !info.name.isEmpty { return info.name }
        return attachment.name.isEmpty ? String(localized: "Webxdc.card.kind", defaultValue: "App") : attachment.name
    }

    private var stateLine: String {
        WebxdcStateLine.join(document: document, summary: summary)
    }

    private var startTitle: String {
        fileURL == nil
            ? String(localized: "Webxdc.card.fetchAndStart", defaultValue: "Fetch and start")
            : String(localized: "Webxdc.card.start", defaultValue: "Start")
    }

    /// The manifest's icon, or the extension in a rounded square.
    @ViewBuilder
    private var iconView: some View {
        if let icon {
            Image(uiImage: icon)
                .resizable()
                .scaledToFill()
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        } else {
            Text(extensionGlyph)
                .font(SharedStyle.Fonts.sub1.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.white)
                .frame(width: 44, height: 44)
                .background {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(SharedStyle.Colors.Elements.active)
                }
        }
    }

    private var extensionGlyph: String {
        let ext = (attachment.name as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "XDC" : String(ext.prefix(4))
    }

    // MARK: - The file

    private func loadState() async {
        guard let service = try? env.attachmentService() else { return }
        await apply(await service.state(of: attachment, account: owner))
    }

    private func followAttachmentEvents() async {
        guard let service = try? env.attachmentService() else { return }
        let events = await service.events()
        for await event in events {
            guard event.account == owner, event.url == attachment.url else { continue }
            await apply(event.state)
        }
    }

    private func apply(_ state: AttachmentState) async {
        guard case .loaded(let url, _) = state else { return }
        guard fileURL != url else { return }
        fileURL = url
        await describe(url)
    }

    /// `webxdc info` on the fetched file: the manifest's name and icon.
    private func describe(_ url: URL) async {
        guard let api = try? env.api() else { return }
        do {
            let described = try await api.webxdcInfo(owner.rawValue, path: url.path)
            info = described
            icon = WebxdcIcon.image(dataURI: described.icon)
        } catch {
            env.logger.log("webxdc", .warn, "info failed", ["name": attachment.name, "error": error.localizedDescription])
        }
    }

    // MARK: - Updates

    private func followUpdates() async {
        guard !attachment.webxdc.isEmpty, let runtime = try? env.xmppRuntime() else { return }
        let events = await runtime.events()
        for await event in events {
            guard event.account == owner,
                  case .webxdcUpdate(let jid, let instance, _, let document, let summary, _) = event.kind,
                  instance == attachment.webxdc,
                  ChatEntry.stripJoin(jid) == chat.rawValue
            else { continue }
            if !document.isEmpty { self.document = document }
            if !summary.isEmpty { self.summary = summary }
        }
    }

    // MARK: - Start

    private func start() {
        errorMessage = nil
        if let fileURL {
            launch = WebxdcLaunch(fileURL: fileURL)
            return
        }
        guard !isFetching else { return }
        isFetching = true
        Task { @MainActor in
            defer { isFetching = false }
            guard let service = try? env.attachmentService() else {
                errorMessage = String(localized: "Webxdc.card.fetchFailed", defaultValue: "The app could not be fetched.")
                return
            }
            await service.fetch(attachment, account: owner, chat: chat, automatic: false)
            let state = await service.state(of: attachment, account: owner)
            guard case .loaded(let url, _) = state else {
                errorMessage = String(localized: "Webxdc.card.fetchFailed", defaultValue: "The app could not be fetched.")
                return
            }
            if fileURL != url {
                fileURL = url
                await describe(url)
            }
            launch = WebxdcLaunch(fileURL: url)
        }
    }
}

/// The sheet's item: the fetched `.xdc` to run.
struct WebxdcLaunch: Identifiable, Equatable {
    let fileURL: URL

    var id: String { fileURL.path }
}
