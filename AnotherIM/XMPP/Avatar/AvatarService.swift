import another_logger_swift
import AnotherXMPPC
import Foundation
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
final class AvatarService: ObservableObject {
    private nonisolated static let maximumPublishPNGBytes = 46 * 1024
    private nonisolated static let publishDimensions = [256, 224, 192, 160, 128, 96, 64]

    private struct Key: Hashable {
        let account: BareJID
        let jid: BareJID
    }

    private struct HTTPKey: Hashable {
        let account: BareJID
        let clientID: XMPPClientID
        let requestID: UInt64
    }

    private struct PreparedAvatar {
        let data: Data
        let width: UInt32
        let height: UInt32
    }

    private enum HTTPFetchResult {
        case success(Data)
        case invalid
        case overflow
        case io
    }

    @Published private var entries: [Key: UIImage] = [:]
    @Published private var updatingAccounts = Set<BareJID>()

    private let runtime: XMPPRuntime?
    private let logger: LogSink
    private var eventTask: Task<Void, Never>?
    private var observed = Set<Key>()
    private var loaded = Set<Key>()
    private var refreshed = Set<Key>()
    private var httpTasks: [HTTPKey: Task<Void, Never>] = [:]

    init(runtime: XMPPRuntime?, logger: LogSink) {
        self.runtime = runtime
        self.logger = logger
    }

    deinit {
        eventTask?.cancel()
        for task in httpTasks.values {
            task.cancel()
        }
    }

    func start() {
        guard eventTask == nil, let runtime else { return }
        eventTask = Task { [weak self] in
            let events = await runtime.events()
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
    }

    func request(_ jid: BareJID, account: BareJID) async {
        guard let runtime else { return }
        let key = Key(account: account, jid: jid)
        observed.insert(key)

        if loaded.insert(key).inserted {
            do {
                try apply(await runtime.avatarSnapshot(for: jid, account: account), for: key)
            } catch {
                loaded.remove(key)
            }
        }

        await refreshIfNeeded(key)
    }

    func iconType(for jid: BareJID, account: BareJID) -> SharedListRowIconType {
        guard let image = entries[Key(account: account, jid: jid)] else {
            return .charCircle(jid)
        }
        return .image(Image(uiImage: image), .clear)
    }

    func image(for jid: BareJID, account: BareJID) -> UIImage? {
        entries[Key(account: account, jid: jid)]
    }

    func hasAvatar(for jid: BareJID, account: BareJID) -> Bool {
        entries[Key(account: account, jid: jid)] != nil
    }

    func isUpdating(_ account: BareJID) -> Bool {
        updatingAccounts.contains(account)
    }

    func publish(_ sourceData: Data, account: BareJID) async throws {
        guard let runtime else {
            throw XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED)
        }
        guard updatingAccounts.insert(account).inserted else {
            throw XMPPError.from(code: AXC_STATUS_BUSY)
        }
        defer {
            updatingAccounts.remove(account)
        }

        let prepared = try await Task.detached(priority: .userInitiated) {
            try Self.prepare(sourceData)
        }.value
        guard let image = UIImage(data: prepared.data) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let key = Key(account: account, jid: account)
        let previousImage = entries[key]
        observed.insert(key)
        entries[key] = image

        do {
            guard let clientID = await runtime.clientID(for: account) else {
                throw AccountManagementError.unavailable(account)
            }
            let operationID = try await runtime.setAvatar(
                AvatarPublish(
                    data: prepared.data,
                    mimeType: "image/png",
                    width: prepared.width,
                    height: prepared.height
                ),
                account: account
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
            await reload(key)
        } catch {
            if let previousImage {
                entries[key] = previousImage
            } else {
                entries.removeValue(forKey: key)
            }
            throw error
        }
    }

    func clear(account: BareJID) async throws {
        guard let runtime else {
            throw XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED)
        }
        guard updatingAccounts.insert(account).inserted else {
            throw XMPPError.from(code: AXC_STATUS_BUSY)
        }
        defer {
            updatingAccounts.remove(account)
        }

        guard let clientID = await runtime.clientID(for: account) else {
            throw AccountManagementError.unavailable(account)
        }
        let operationID = try await runtime.clearAvatar(account: account)
        _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        await reload(Key(account: account, jid: account))
    }

    func removeAccount(_ account: BareJID) {
        observed.subtract(observed.filter { $0.account == account })
        loaded.subtract(loaded.filter { $0.account == account })
        refreshed.subtract(refreshed.filter { $0.account == account })
        entries = entries.filter { $0.key.account != account }
        updatingAccounts.remove(account)
        cancelHTTP(account: account)
    }

    func removeAll() {
        for task in httpTasks.values {
            task.cancel()
        }
        httpTasks.removeAll()
        observed.removeAll()
        loaded.removeAll()
        refreshed.removeAll()
        entries.removeAll()
        updatingAccounts.removeAll()
    }
}

private extension AvatarService {
    func handle(_ event: XMPPEvent) async {
        switch event.kind {
        case .avatarChanged(let jid, let avatar):
            guard let account = event.account else { return }
            let key = Key(account: account, jid: jid)
            guard observed.contains(key) else { return }
            loaded.insert(key)
            apply(avatar, for: key)

        case .avatarHTTPRequest(let request):
            guard let account = event.account else { return }
            startHTTP(request, account: account, clientID: event.clientID)

        case .sessionReady:
            guard let account = event.account else { return }
            refreshed.subtract(refreshed.filter { $0.account == account })
            for key in observed where key.account == account {
                await refreshIfNeeded(key)
            }

        case .disconnected:
            if let account = event.account {
                refreshed.subtract(refreshed.filter { $0.account == account })
            }
            cancelHTTP(clientID: event.clientID)

        default:
            break
        }
    }

    private func reload(_ key: Key) async {
        guard let runtime else { return }
        observed.insert(key)
        do {
            let snapshot = try await runtime.avatarSnapshot(for: key.jid, account: key.account)
            loaded.insert(key)
            apply(snapshot, for: key)
        } catch {
            loaded.remove(key)
        }
    }

    private func refreshIfNeeded(_ key: Key) async {
        guard let runtime, !refreshed.contains(key) else { return }
        guard await runtime.state(for: key.account).permitsOnlineActions else { return }

        do {
            _ = try await runtime.refreshAvatar(key.jid, account: key.account)
            refreshed.insert(key)
        } catch {
            logger.log(
                "[avatar]",
                .trace,
                "avatar refresh dispatch failed",
                [
                    "account": key.account.rawValue,
                    "jid": key.jid.rawValue,
                    "error": error.localizedDescription
                ],
                nil
            )
        }
    }

    private func apply(_ snapshot: AvatarSnapshot?, for key: Key) {
        guard let snapshot else {
            entries.removeValue(forKey: key)
            return
        }
        guard let image = UIImage(data: snapshot.data) else {
            entries.removeValue(forKey: key)
            return
        }
        entries[key] = image
    }
}

private extension AvatarService {
    func startHTTP(
        _ request: XMPPAvatarHTTPRequest,
        account: BareJID,
        clientID: XMPPClientID
    ) {
        let key = HTTPKey(
            account: account,
            clientID: clientID,
            requestID: request.requestID
        )
        guard httpTasks[key] == nil else { return }
        guard
            let url = URL(string: request.url),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
        else {
            Task {
                await completeHTTP(.invalid, request: request, clientID: clientID)
            }
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            let result = await Self.fetchHTTP(
                url: url,
                expectedByteCount: request.expectedByteCount
            )
            guard !Task.isCancelled else { return }
            await completeHTTP(result, request: request, clientID: clientID)
            httpTasks.removeValue(forKey: key)
        }
        httpTasks[key] = task
    }

    private func completeHTTP(_ result: HTTPFetchResult, request: XMPPAvatarHTTPRequest, clientID: XMPPClientID) async {
        guard let runtime else { return }

        let status: axc_status_t
        let data: Data?
        switch result {
        case .success(let value):
            status = AXC_STATUS_OK
            data = value

        case .invalid:
            status = AXC_STATUS_INVALID_ARGUMENT
            data = nil

        case .overflow:
            status = AXC_STATUS_OVERFLOW
            data = nil

        case .io:
            status = AXC_STATUS_IO
            data = nil
        }

        do {
            _ = try await runtime.completeAvatarHTTP(
                requestID: request.requestID,
                status: status,
                data: data,
                clientID: clientID
            )
        } catch {
            logger.log(
                "[avatar]",
                .trace,
                "avatar HTTP completion failed",
                [
                    "client": String(clientID.rawValue),
                    "jid": request.jid.rawValue,
                    "error": error.localizedDescription
                ],
                nil
            )
        }
    }

    func cancelHTTP(clientID: XMPPClientID) {
        let keys = httpTasks.keys.filter { $0.clientID == clientID }
        for key in keys {
            httpTasks[key]?.cancel()
            httpTasks.removeValue(forKey: key)
        }
    }

    func cancelHTTP(account: BareJID) {
        let keys = httpTasks.keys.filter { $0.account == account }
        for key in keys {
            httpTasks[key]?.cancel()
            httpTasks.removeValue(forKey: key)
        }
    }

    private nonisolated static func fetchHTTP(url: URL, expectedByteCount: Int) async -> HTTPFetchResult {
        do {
            let (fileURL, response) = try await URLSession.shared.download(from: url)
            guard
                let response = response as? HTTPURLResponse,
                (200 ... 299).contains(response.statusCode)
            else {
                return .io
            }

            let values = try fileURL.resourceValues(forKeys: [.fileSizeKey])
            guard let fileSize = values.fileSize, fileSize >= 0 else {
                return .io
            }
            guard fileSize == expectedByteCount else {
                return fileSize > expectedByteCount ? .overflow : .invalid
            }

            return try .success(Data(contentsOf: fileURL, options: .mappedIfSafe))
        } catch {
            return .io
        }
    }

    private nonisolated static func prepare(_ sourceData: Data) throws -> PreparedAvatar {
        guard let source = CGImageSourceCreateWithData(sourceData as CFData, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        for dimension in publishDimensions {
            let avatar = try prepare(source, maximumDimension: dimension)
            if avatar.data.count <= maximumPublishPNGBytes {
                return avatar
            }
        }

        throw XMPPError.from(code: AXC_STATUS_OVERFLOW)
    }

    private nonisolated static func prepare(_ source: CGImageSource, maximumDimension: Int) throws -> PreparedAvatar {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumDimension
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let output = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                output,
                UTType.png.identifier as CFString,
                1,
                nil
            )
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown)
        }

        return PreparedAvatar(
            data: output as Data,
            width: UInt32(image.width),
            height: UInt32(image.height)
        )
    }
}
