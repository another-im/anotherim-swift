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
/// refused waits for a tap (`automatic` false). A failed URL is not asked
/// again until `forgetFailures`, so a grid does not loop on it.
actor StickerPictures {
    /// How many pictures are fetched at once.
    static let parallelFetches = 4

    nonisolated(unsafe) private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    private let account: String
    private let runtime: @Sendable () async -> XMPPRuntime?
    private var transfers: TackyTransfers?
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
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

    /// The picture at `url`: from memory, from disk, else fetched. `from`
    /// empty is the reader's own picture; else whose it is, and the fetch
    /// is automatic unless `automatic` is false (a tap). `nil` when it
    /// could not be had.
    func image(url: String, from: String = "", automatic: Bool = true) async -> UIImage? {
        guard !url.isEmpty else { return nil }
        if let image = Self.cached(url) { return image }
        let fileURL = Self.fileURL(url: url, account: account)
        if let image = await Self.decode(fileURL) {
            Self.memory.setObject(image, forKey: url as NSString)
            return image
        }
        let isForeign = !from.isEmpty && automatic
        if isForeign, failed.contains(url) { return nil }
        if let running = inFlight[url] { return await running.value }
        let task = Task { await self.fetch(url: url, to: fileURL, from: from, isForeign: isForeign) }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if image == nil { failed.insert(url) } else { failed.remove(url) }
        return image
    }

    /// Ask again for what failed: a picker or a sheet opened anew.
    func forgetFailures() {
        failed.removeAll()
    }

    private func fetch(url: String, to fileURL: URL, from: String, isForeign: Bool) async -> UIImage? {
        guard let httpsURL = URL(string: url), httpsURL.scheme?.lowercased() == "https" else { return nil }
        guard let account = try? BareJID(account) else { return nil }
        await acquire()
        defer { release() }
        guard let transfers = await currentTransfers() else { return nil }
        do {
            try Self.prepareDirectory(fileURL.deletingLastPathComponent())
            let partURL = fileURL.appendingPathExtension("part")
            try await transfers.download(
                from: httpsURL,
                to: partURL,
                maximumByteCount: isForeign ? StickerRules.foreignPictureMaxBytes : 0,
                account: account,
                automatic: isForeign,
                sender: isForeign ? from : nil,
                isSticker: isForeign
            ) { _ in }
            try? FileManager.default.removeItem(at: fileURL)
            try FileManager.default.moveItem(at: partURL, to: fileURL)
        } catch {
            return nil
        }
        guard let image = await Self.decode(fileURL) else {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
        Self.memory.setObject(image, forKey: url as NSString)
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

    private static func decode(_ fileURL: URL) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
            return UIImage(contentsOfFile: fileURL.path)?.preparingForDisplay()
        }.value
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
