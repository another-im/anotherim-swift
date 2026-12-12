import Foundation
import UIKit

/// The pictures of sticker packs, for the picker and the pack sheets: each
/// fetched by libtacky's `http download` (TackyTransfers), kept on disk
/// under Caches/Stickers -- one file per URL, per account, under the data
/// protection the attachment cache has, out of backups -- and decoded off
/// the main actor into a memory cache the views read first.
///
/// Whose ask a fetch is follows anotherim-js (views/sticker-pack-sheet.ts,
/// `loadStickers`): a picture of the account's own packs is the reader's
/// (no `-auto`); any other (a pack previewed from a received sticker, the
/// catalogue's) is the client's own decision, named with its owner (`from`,
/// the JID the pack's URI names) and `-sticker 1`, so libtacky's
/// attachment_autofetch_stickers rule judges it, capped at 512 KiB and a
/// few at a time (the audit of 2026-10-26, finding 7). One the rule
/// refused waits for a tap (`automatic` false), which is the reader's ask
/// but still a stranger's file: capped all the same. A failed URL, the
/// reader's own or not, is not asked again by itself until
/// `forgetFailures`, so a grid does not loop on it (anotherim-js skips any
/// URL with a transfer state). A fetch nobody waits for any more (every
/// cell that asked has gone) is cancelled, which `http cancel`s it.
/// Decoded by `StickerDecoder`, never at a file's full size.
actor StickerPictures {
    /// How many pictures are fetched at once.
    static let parallelFetches = 4

    nonisolated(unsafe) static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    /// A fetch under way and the asks waiting on it, each answered when it
    /// lands or, cancelled, at once.
    private struct Fetch {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<UIImage?, Never>] = [:]
    }

    private let account: String
    private let runtime: @Sendable () async -> XMPPRuntime?
    private var transfers: TackyTransfers?
    private var inFlight: [String: Fetch] = [:]
    private var failed = Set<String>()
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(account: String, runtime: @escaping @Sendable () async -> XMPPRuntime?) {
        self.account = account
        self.runtime = runtime
    }

    /// The picture already decoded, for a view's first frame.
    nonisolated static func cached(_ url: String) -> UIImage? {
        memory.object(forKey: url as NSString)
    }

    private nonisolated static func remember(_ image: UIImage, url: String) {
        memory.setObject(image, forKey: url as NSString, cost: PeerImageDecoder.cost(of: image))
    }

    /// The picture at `url`: from memory, from disk, else fetched. `from`
    /// empty is the reader's own picture; else whose it is, capped at
    /// `StickerRules.foreignPictureMaxBytes`, and the fetch is automatic
    /// unless `automatic` is false (a tap). `nil` when it could not be had,
    /// or the asking task was cancelled.
    func image(url: String, from: String = "", automatic: Bool = true) async -> UIImage? {
        guard !url.isEmpty else { return nil }
        if let image = Self.cached(url) { return image }
        let fileURL = Self.fileURL(url: url, account: account)
        if let image = await StickerDecoder.image(at: fileURL) {
            Self.remember(image, url: url)
            return image
        }
        if automatic, failed.contains(url) { return nil }
        guard !Task.isCancelled else { return nil }
        if inFlight[url] == nil {
            let id = UUID()
            let ask = StickerRules.pictureAsk(from: from, automatic: automatic)
            let task = Task {
                let image = await self.fetch(url: url, to: fileURL, ask: ask)
                self.finish(url: url, id: id, image: image)
            }
            inFlight[url] = Fetch(id: id, task: task)
        }
        let waiter = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if inFlight[url] == nil {
                    continuation.resume(returning: Self.cached(url))
                } else {
                    inFlight[url]?.waiters[waiter] = continuation
                }
            }
        } onCancel: {
            Task { await self.leave(url: url, waiter: waiter) }
        }
    }

    /// Ask again for what failed: a picker or a sheet opened anew.
    func forgetFailures() {
        failed.removeAll()
    }

    private func finish(url: String, id: UUID, image: UIImage?) {
        guard let fetch = inFlight[url], fetch.id == id else { return }
        inFlight[url] = nil
        if image == nil { failed.insert(url) } else { failed.remove(url) }
        for waiter in fetch.waiters.values {
            waiter.resume(returning: image)
        }
    }

    /// One ask stopped waiting; the last one out cancels the fetch, which
    /// is then neither a failure nor kept.
    private func leave(url: String, waiter: UUID) {
        guard var fetch = inFlight[url], let continuation = fetch.waiters.removeValue(forKey: waiter) else { return }
        continuation.resume(returning: nil)
        if fetch.waiters.isEmpty {
            inFlight[url] = nil
            fetch.task.cancel()
        } else {
            inFlight[url] = fetch
        }
    }

    private func fetch(url: String, to fileURL: URL, ask: StickerRules.PictureAsk) async -> UIImage? {
        guard let httpsURL = URL(string: url), httpsURL.scheme?.lowercased() == "https" else { return nil }
        guard let account = try? BareJID(account) else { return nil }
        await acquire()
        defer { release() }
        guard !Task.isCancelled, let transfers = await currentTransfers() else { return nil }
        do {
            try Self.prepareDirectory(fileURL.deletingLastPathComponent())
            let partURL = fileURL.appendingPathExtension("part")
            try await transfers.download(
                from: httpsURL,
                to: partURL,
                maximumByteCount: ask.maximumByteCount,
                account: account,
                automatic: ask.automatic,
                sender: ask.sender,
                isSticker: ask.automatic
            ) { _ in }
            try? FileManager.default.removeItem(at: fileURL)
            try FileManager.default.moveItem(at: partURL, to: fileURL)
        } catch {
            return nil
        }
        guard let image = await StickerDecoder.image(at: fileURL) else {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
        Self.remember(image, url: url)
        return image
    }

    private func currentTransfers() async -> TackyTransfers? {
        if let transfers { return transfers }
        guard let runtime = await runtime() else { return nil }
        let made = TackyTransfers(api: runtime.api)
        transfers = made
        return made
    }

    private func acquire() async {
        if running < Self.parallelFetches {
            running += 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().resume()
        }
    }

    // MARK: - Disk

    private static func fileURL(url: String, account: String) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches
            .appendingPathComponent("Stickers", isDirectory: true)
            .appendingPathComponent(AttachmentStore.key(for: account), isDirectory: true)
            .appendingPathComponent(AttachmentStore.key(for: url), isDirectory: false)
    }

    private static func prepareDirectory(_ url: URL) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableURL = url
        try mutableURL.setResourceValues(values)
    }
}
