import SwiftUI
import UIKit

/// an app in a chat (anotherim-js views/rows/webxdc-card.ts): its icon and name, what its updates say of it, and Download
/// or Open
struct ChatWebxdcCardView: View {
    let attachment: TackyAttachment
    let message: TackyMessage
    let owner: BareJID
    let chat: BareJID

    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.attachmentStates) private var hub
    @Environment(\.scrollEngineRowResized) private var rowResized
    @Environment(\.chatCardActions) private var actions
    @State private var state: AttachmentState = .notLoaded
    @State private var card: WebxdcCard?

    var body: some View {
        ChatWebxdcCardFace(
            title: title, lines: lines, icon: card?.icon, isOwn: message.isOutgoing, action: action, isBusy: card?.isOpening == true
        )
        .task(id: attachment.url) { await observe() }
        .task(id: path) { await read() }
        .onChange(of: lines) { rowResized() }
        .onChange(of: title) { rowResized() }
        .onChange(of: action == nil) { rowResized() }
    }

    private var path: String? {
        guard case .loaded(let fileURL, _) = state else { return nil }
        return fileURL.path
    }

    private var title: String {
        if let name = card?.name, !name.isEmpty { return name }
        let name = AttachmentNaming.displayName(for: attachment)
        return name.lowercased().hasSuffix(".xdc") ? String(name.dropLast(4)) : name
    }

    private var lines: [String] {
        if card?.state == WebxdcCard.State.none {
            return [String(localized: "Webxdc.error.noApp", defaultValue: "This app cannot be opened here.")]
        }
        switch state {
        case .loading(let fraction):
            return [
                attachment.size > 0 && fraction > 0
                    ? AttachmentFormatting.progress(fraction, of: attachment.size) : String(localized: .chatAttachmentsDownloading)
            ]

        case .failed(let words):
            return [words]

        case .notLoaded:
            return [file]

        case .loaded:
            if case .failed(let words) = card?.state { return [words] }
            let said = card?.lines ?? []
            return said.isEmpty ? [file] : said
        }
    }

    /// a described app's name is out of its own archive, so only the file's is unconfirmed
    private var file: String {
        let app = String(localized: "Webxdc.card.app", defaultValue: "App")
        let size = attachment.size > 0 ? AttachmentFormatting.byteCount(attachment.size) : ""
        let words = [app, size].filter { !$0.isEmpty }.joined(separator: " · ")
        return card?.state == .ready ? words : attachment.nameNoted(words)
    }

    private var action: ChatCardAction? {
        guard card?.state != WebxdcCard.State.none else { return nil }
        switch state {
        case .notLoaded:
            return ChatCardAction(title: String(localized: "Chat.Attachments.download", defaultValue: "Download"), isMain: true) {
                Task { await fetch() }
            }

        case .loading:
            return ChatCardAction(title: String(localized: .globalCancel)) {
                Task { await service?.cancel(attachment, account: owner) }
            }

        case .failed:
            return ChatCardAction(title: String(localized: .globalRetry), isMain: true) { Task { await fetch() } }

        case .loaded(let fileURL, _):
            return ChatCardAction(title: String(localized: "Chat.link.open", defaultValue: "Open"), isMain: true) {
                if let card { actions.openApp(card, message, fileURL.path) }
            }
        }
    }

    private var service: AttachmentService? {
        try? env.attachmentService()
    }

    private func fetch() async {
        await service?.fetch(attachment, account: owner, chat: chat, automatic: false)
    }

    private func read() async {
        // a room's row names its `?join` chat; the bare address is a private chat with it
        let jid = message.raw["chat_jid"].stringValue
        guard let place = WebxdcPlace(message: message, account: owner.rawValue, chat: jid.isEmpty ? chat.rawValue : jid) else { return }
        let card = env.webxdc.card(place)
        self.card = card
        if card.state != .ready { await env.webxdc.read(card, path: path) }
    }

    /// the file's state, then its changes, as `AttachmentBubbleView` hears them
    private func observe() async {
        guard let service else { return }
        let states = hub?.states(of: attachment.url)
        let current = await service.state(of: attachment, account: owner)
        state = current
        hub?.note(current, url: attachment.url)
        if let states {
            for await next in states where !Task.isCancelled { state = next }
            return
        }
        for await event in await service.events() where !event.isUpload && event.account == owner && event.url == attachment.url {
            state = event.state
        }
    }
}

struct ChatWebxdcCardFace: View {
    let title: String
    let lines: [String]
    let icon: UIImage?
    let isOwn: Bool
    let action: ChatCardAction?
    var isBusy = false

    var body: some View {
        ChatCard(isOwn: isOwn, actions: action.map { [$0] } ?? []) {
            if let icon {
                let side = SharedStyle.scaled(ChatCardMeasure.picture)
                Image(uiImage: icon)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                ChatCardGlyph(systemImage: "square.grid.2x2.fill", isOwn: isOwn)
            }
        } lines: {
            ChatCardLines(title: title, lines: lines, isOwn: isOwn)
        }
        .disabled(isBusy)
    }
}
