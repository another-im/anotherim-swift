import Combine
import ImageIO
import SwiftUI
import UIKit

/// The files queued over one chat's composer, waiting for Send (anotherim-js
/// state/drafts.ts, `Draft.tray`, and views/composer.ts's `#tray`): a pick,
/// a paste or a drop puts them here and starts their upload at once (the
/// user, 2026-11-12) where the chat's files go up encrypted, else at Send
/// (anotherim-js staging.ts), but no message goes before Send; Send takes them
/// with the field's words as their caption and sends what went up,
/// waiting for what is still going (`ChatViewModel.sendTray`). Kept per
/// chat for the session (`ComposerTrays`), so leaving a chat and coming
/// back finds them, as the draft is.
@MainActor
final class ComposerTray: ObservableObject {
    /// Where one file's early upload stands, for its tile.
    enum Upload: Equatable {
        case uploading(fraction: Double)
        case uploaded
        /// The words for the reader; the tile offers to try again.
        case failed(String)
    }

    /// In the order they were picked.
    @Published private(set) var items: [PickedAttachment] = []
    /// Each file's upload, by its id; none for a file with no uploader.
    @Published private(set) var uploads: [String: Upload] = [:]
    /// Who carries the uploads: the attachment service, or nobody (a tray
    /// made bare uploads nothing and Send does it all, as before).
    var uploader: (any ComposerTrayUploader)?

    var isEmpty: Bool {
        items.isEmpty
    }

    /// Queue files after those already here, as many as `limit` lets in
    /// all; files the chat does not take (`allowsFiles` off: pictures
    /// only) and those over the limit are left out. Returns what went in.
    @discardableResult
    func add(_ picked: [PickedAttachment], allowsFiles: Bool = true, limit: Int = .max) -> [PickedAttachment] {
        let allowed = picked.filter { allowsFiles || $0.isImage }
        let taken = Array(allowed.prefix(max(0, limit - items.count)))
        for item in picked where !taken.contains(item) {
            Self.discard(item)
        }
        items.append(contentsOf: taken)
        for item in taken {
            stage(item)
        }
        return taken
    }

    /// Its cross: out of the tray, its upload stopped, and the app's own
    /// copy of it deleted once nothing reads it.
    func remove(id: String) {
        guard let at = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: at)
        uploads[id] = nil
        guard let uploader else { return Self.discard(item) }
        uploader.unstage(item) { Self.discard(item) }
    }

    /// Not put up ahead of Send (a chat in the clear): no ring, Send uploads it.
    func waitForSend(id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        uploads[id] = nil
    }

    /// A failed tile's retry.
    func retry(id: String) {
        guard case .failed = uploads[id], let item = items.first(where: { $0.id == id }) else { return }
        stage(item)
    }

    /// What the uploader says of one of the files; a file gone from the
    /// tray (removed, or Send's now) is not told any more.
    func note(_ upload: PendingUpload) {
        guard items.contains(where: { $0.id == upload.id }) else { return }
        if let error = upload.error {
            uploads[upload.id] = .failed(error)
        } else if upload.finished {
            // Dropped under it (the store locked): it goes again on a retry.
            uploads[upload.id] = .failed(String(localized: .globalCancel))
        } else if upload.fraction >= 1 {
            uploads[upload.id] = .uploaded
        } else {
            uploads[upload.id] = .uploading(fraction: upload.fraction)
        }
    }

    /// Everything, for Send: the tray is empty after, and the uploads
    /// under way are Send's from here.
    func take() -> [PickedAttachment] {
        defer {
            items = []
            uploads = [:]
        }
        return items
    }

    private func stage(_ item: PickedAttachment) {
        uploader?.stage(item, tray: self)
    }

    private static func discard(_ item: PickedAttachment) {
        if item.temporary, let url = item.fileURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Whether Send does anything (drafts.ts `canSend`, composer.ts
    /// `composerAction`): words, or files in the tray -- but an edit is
    /// words alone, the tray does not go with it.
    nonisolated static func canSend(words: String, trayCount: Int, editing: Bool) -> Bool {
        !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (trayCount > 0 && !editing)
    }

    /// What Send makes of the field and the tray (drafts.ts `send`).
    struct Outgoing: Equatable {
        /// The files, the caption on the one when it is one file.
        var files: [PickedAttachment]
        /// One message for them all, its caption under it.
        var isAlbum: Bool
        /// The album's caption.
        var caption: String?
    }

    /// Two files or more go as one album with the words as its caption,
    /// one file as a file with them as its caption, as anotherim-js does;
    /// a reply goes on the file or the album, the caption with it.
    nonisolated static func outgoing(words: String, items: [PickedAttachment]) -> Outgoing {
        let body = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let caption = body.isEmpty ? nil : body
        let isAlbum = items.count >= 2
        let files = isAlbum ? items.map { $0.captioned(nil) } : items.map { $0.captioned(caption) }
        return Outgoing(files: files, isAlbum: isAlbum, caption: isAlbum ? caption : nil)
    }
}

/// The trays of every chat, for the session (drafts.ts keeps them by
/// account and chat): a chat's screen is made anew each time it opens.
@MainActor
final class ComposerTrays {
    private var trays: [String: ComposerTray] = [:]
    private let service: @MainActor () -> AttachmentService?

    /// `service` uploads the trays' files; one that answers nil leaves them for Send.
    init(service: @escaping @MainActor () -> AttachmentService? = { nil }) {
        self.service = service
    }

    func tray(account: BareJID, chat: String) -> ComposerTray {
        let key = "\(account.rawValue)\n\(chat)"
        if let tray = trays[key] { return tray }
        let tray = ComposerTray()
        tray.uploader = TrayUploads(account: account, chat: chat, service: service)
        trays[key] = tray
        return tray
    }
}

/// What a tray asks of whoever uploads its files ahead of Send.
@MainActor
protocol ComposerTrayUploader: AnyObject {
    /// Start the file's upload, or start it again after a failure; what
    /// becomes of it is told to `tray.note`, or `tray.waitForSend` when it
    /// is not put up before Send.
    func stage(_ item: PickedAttachment, tray: ComposerTray)
    /// Stop it and forget it; `then` runs once nothing reads the file.
    func unstage(_ item: PickedAttachment, then: @escaping @MainActor () -> Void)
}

/// One chat's tray over `AttachmentService.stage`: the service's reports
/// come back through one stream, so the tray hears them in their order.
@MainActor
private final class TrayUploads: ComposerTrayUploader {
    private let account: BareJID
    private let chat: String
    private let service: @MainActor () -> AttachmentService?
    /// a report, or nil when the file waits for send
    private typealias Report = (id: String, upload: PendingUpload?)

    private var reports: AsyncStream<Report>.Continuation?

    init(account: BareJID, chat: String, service: @escaping @MainActor () -> AttachmentService?) {
        self.account = account
        self.chat = chat
        self.service = service
    }

    func stage(_ item: PickedAttachment, tray: ComposerTray) {
        guard let service = service() else { return tray.note(Self.failed(item, XMPPError.notRunning.message)) }
        let report = continuation(for: tray)
        let account = account
        let chat = chat
        Task {
            let ahead = await service.stage(item, account: account, chat: chat) { report.yield((id: $0.id, upload: $0)) }
            if !ahead {
                report.yield((id: item.id, upload: nil))
            }
        }
    }

    func unstage(_ item: PickedAttachment, then: @escaping @MainActor () -> Void) {
        guard let service = service() else { return then() }
        let account = account
        Task {
            await service.unstage(id: item.id, account: account)
            then()
        }
    }

    private func continuation(for tray: ComposerTray) -> AsyncStream<Report>.Continuation {
        if let reports { return reports }
        let (stream, continuation) = AsyncStream<Report>.makeStream(bufferingPolicy: .unbounded)
        reports = continuation
        Task { [weak tray] in
            for await (id, upload) in stream {
                if let upload {
                    tray?.note(upload)
                } else {
                    tray?.waitForSend(id: id)
                }
            }
        }
        return continuation
    }

    private static func failed(_ item: PickedAttachment, _ error: String) -> PendingUpload {
        PendingUpload(id: item.id, chat: "", name: item.name, fraction: 0, error: error, finished: false)
    }
}

extension PickedAttachment {
    /// The same file with these words as its caption, or none.
    func captioned(_ caption: String?) -> PickedAttachment {
        PickedAttachment(
            id: id,
            source: source,
            name: name,
            mime: mime,
            size: size,
            caption: caption,
            voiceDurationMilliseconds: voiceDurationMilliseconds,
            temporary: temporary
        )
    }
}
