import AnotherXMPPC
import CoreTransferable
import CryptoKit
import Foundation
import PhotosUI
import UniformTypeIdentifiers

actor AttachmentDraftStore {
    private static let stateMarker = ".state"
    private static let submittedState = "submitted"

    private let rootURL: URL
    private let sessionID = UUID().uuidString.lowercased()

    init(applicationSupportURL: URL) {
        rootURL = applicationSupportURL.appendingPathComponent(
            "attachment-staging",
            isDirectory: true
        )
    }

    func stage(_ item: PhotosPickerItem, localID: String, account: BareJID) async throws -> MessageAttachmentDraft {
        guard let imported = try await item.loadTransferable(type: PhotoAttachmentImport.self) else {
            throw CocoaError(.fileReadUnknown)
        }
        defer {
            try? FileManager.default.removeItem(at: imported.url.deletingLastPathComponent())
        }
        let contentType = item.supportedContentTypes.first {
            $0.conforms(to: .image) || $0.conforms(to: .movie)
        }
        return try stage(
            imported.url,
            contentType: contentType,
            localID: localID,
            account: account,
            requiresSecurityScope: false
        )
    }

    func stage(_ sourceURL: URL, localID: String, account: BareJID) throws -> MessageAttachmentDraft {
        try stage(
            sourceURL,
            contentType: nil,
            localID: localID,
            account: account,
            requiresSecurityScope: true
        )
    }

    func discard(_ draft: MessageAttachmentDraft) {
        remove(draft.sourceURL)
    }

    func discard(_ drafts: [MessageAttachmentDraft]) {
        for draft in drafts {
            remove(draft.sourceURL)
        }
    }

    func contains(localID: String, account: BareJID) -> Bool {
        guard let directoryURL = directoryURL(for: localID, account: account) else { return false }
        return FileManager.default.fileExists(atPath: directoryURL.path)
    }

    func recoverSubmittedLocalIDs(account: BareJID) -> [String] {
        let urls = try? FileManager.default.contentsOfDirectory(
            at: accountDirectoryURL(for: account),
            includingPropertiesForKeys: nil
        )
        var submitted: [String] = []
        for url in urls ?? [] {
            let localID = url.lastPathComponent
            guard UUID(uuidString: localID) != nil else { continue }
            switch draftState(in: url) {
            case Self.submittedState:
                submitted.append(localID)

            case sessionID:
                break

            default:
                try? FileManager.default.removeItem(at: url)
            }
        }
        return submitted
    }

    func markSubmitted(localID: String, account: BareJID) throws {
        guard let directoryURL = directoryURL(for: localID, account: account) else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        try writeState(Self.submittedState, in: directoryURL)
    }

    func markUnsubmitted(localID: String, account: BareJID) throws {
        guard let directoryURL = directoryURL(for: localID, account: account) else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        try writeState(sessionID, in: directoryURL)
    }

    func release(localID: String, account: BareJID) {
        guard let directoryURL = directoryURL(for: localID, account: account) else { return }
        try? FileManager.default.removeItem(at: directoryURL)
        removeEmptyDirectory(directoryURL.deletingLastPathComponent())
    }

    func release(account: BareJID) {
        try? FileManager.default.removeItem(at: accountDirectoryURL(for: account))
    }
}

private extension AttachmentDraftStore {
    func accountDirectoryURL(for account: BareJID) -> URL {
        let digest = Data(SHA256.hash(data: Data(account.rawValue.utf8)))
        let name = digest.base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        return rootURL.appendingPathComponent(name, isDirectory: true)
    }

    func directoryURL(for localID: String, account: BareJID) -> URL? {
        guard UUID(uuidString: localID) != nil else { return nil }
        return accountDirectoryURL(for: account).appendingPathComponent(
            localID.lowercased(),
            isDirectory: true
        )
    }

    func stage(
        _ sourceURL: URL,
        contentType: UTType?,
        localID: String,
        account: BareJID,
        requiresSecurityScope: Bool
    ) throws -> MessageAttachmentDraft {
        let accessed = requiresSecurityScope && sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let values = try sourceURL.resourceValues(forKeys: [
            .contentTypeKey,
            .isRegularFileKey,
            .isSymbolicLinkKey
        ])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }

        let resolvedType = contentType
            ?? values.contentType
            ?? UTType(filenameExtension: sourceURL.pathExtension)
        guard let directoryURL = directoryURL(for: localID, account: account) else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        try createPrivateDirectory(
            accountDirectoryURL: directoryURL.deletingLastPathComponent(),
            directoryURL: directoryURL
        )

        let fileID = UUID()
        let extensionValue = sourceURL.pathExtension.isEmpty
            ? resolvedType?.preferredFilenameExtension ?? ""
            : sourceURL.pathExtension
        var destinationURL = directoryURL.appendingPathComponent(
            fileID.uuidString.lowercased(),
            isDirectory: false
        )
        if !extensionValue.isEmpty {
            destinationURL.appendPathExtension(extensionValue)
        }

        do {
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            try protect(destinationURL)
            try writeState(sessionID, in: directoryURL)
            let byteCount = try destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            return MessageAttachmentDraft(
                id: fileID,
                sourceURL: destinationURL,
                name: normalizedName(sourceURL.lastPathComponent, extensionValue: extensionValue),
                mediaType: normalizedMediaType(resolvedType?.preferredMIMEType),
                byteCount: Int64(byteCount)
            )
        } catch {
            try? FileManager.default.removeItem(at: destinationURL)
            removeDraftDirectoryIfEmpty(directoryURL)
            removeEmptyDirectory(directoryURL.deletingLastPathComponent())
            throw error
        }
    }

    func createPrivateDirectory(accountDirectoryURL: URL, directoryURL: URL) throws {
        try FileManager.default.createDirectory(
            at: accountDirectoryURL,
            withIntermediateDirectories: true
        )
        try protect(rootURL)
        try excludeFromBackup(rootURL)
        try protect(accountDirectoryURL)
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
        try protect(directoryURL)
    }

    func protect(_ url: URL) throws {
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }

    func excludeFromBackup(_ url: URL) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableURL = url
        try mutableURL.setResourceValues(values)
    }

    func normalizedMediaType(_ mediaType: String?) -> String? {
        guard let mediaType else { return nil }
        return mediaType.utf8.count <= Int(AXC_MESSAGE_ATTACHMENT_MEDIA_TYPE_MAX)
            ? mediaType
            : nil
    }

    func normalizedName(_ name: String, extensionValue: String) -> String {
        var value = name.isEmpty ? "attachment" : name
        if (value as NSString).pathExtension.isEmpty, !extensionValue.isEmpty {
            value += ".\(extensionValue)"
        }
        while value.utf8.count > Int(AXC_MESSAGE_ATTACHMENT_NAME_MAX) {
            value.removeLast()
        }
        return value
    }

    func remove(_ fileURL: URL) {
        try? FileManager.default.removeItem(at: fileURL)
        let directoryURL = fileURL.deletingLastPathComponent()
        removeDraftDirectoryIfEmpty(directoryURL)
        removeEmptyDirectory(directoryURL.deletingLastPathComponent())
    }

    func stateMarkerURL(for directoryURL: URL) -> URL {
        directoryURL.appendingPathComponent(Self.stateMarker, isDirectory: false)
    }

    func draftState(in directoryURL: URL) -> String? {
        try? String(contentsOf: stateMarkerURL(for: directoryURL), encoding: .utf8)
    }

    func writeState(_ state: String, in directoryURL: URL) throws {
        let markerURL = stateMarkerURL(for: directoryURL)
        try Data(state.utf8).write(to: markerURL, options: .atomic)
    }

    func removeDraftDirectoryIfEmpty(_ directoryURL: URL) {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil
        ) else {
            return
        }
        guard contents.allSatisfy({ $0.lastPathComponent == Self.stateMarker }) else { return }
        try? FileManager.default.removeItem(at: directoryURL)
    }

    func removeEmptyDirectory(_ directoryURL: URL) {
        guard
            let contents = try? FileManager.default.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: nil
            ),
            contents.isEmpty
        else {
            return
        }
        try? FileManager.default.removeItem(at: directoryURL)
    }
}

private struct PhotoAttachmentImport: Sendable, Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try copy(received.file)
        }
        FileRepresentation(importedContentType: .movie) { received in
            try copy(received.file)
        }
    }

    private static func copy(_ sourceURL: URL) throws -> PhotoAttachmentImport {
        let directoryURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString.lowercased(),
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: false,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        let sourceName = sourceURL.lastPathComponent
        let destinationURL = directoryURL.appendingPathComponent(
            sourceName.isEmpty ? "attachment" : sourceName,
            isDirectory: false
        )
        do {
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: destinationURL.path
            )
            return PhotoAttachmentImport(url: destinationURL)
        } catch {
            try? FileManager.default.removeItem(at: directoryURL)
            throw error
        }
    }
}
