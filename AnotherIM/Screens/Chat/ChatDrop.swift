import SwiftUI
import UniformTypeIdentifiers

/// files dropped on a chat go into its composer's tray, as a picked or a pasted one does
/// (anotherim-js chat-view.ts `#onDrop`, telegram's ChatController `dropInteraction`);
/// words and links dropped are the field's
enum ChatDrop {
    enum Plan: Equatable {
        /// its file under this type
        case file(UTType)
        /// words, a link, a folder: nothing is sent
        case skip
    }

    /// what lights the chat while it is over it: words dragged out of a page are none of these
    static let offeredTypes: [UTType] = [.image, .fileURL, .audiovisualContent, .pdf, .archive, .spreadsheet, .presentation]

    /// the types come best first. a picture goes as a picture; anything else as its first data type,
    /// from disk always (a .txt too), from memory only with no words or link beside it: a selection
    /// dragged out of a page brings a web archive beside its text
    static func plan(for types: [UTType], onDisk: Bool) -> Plan {
        if let picture = types.first(where: { $0.conforms(to: .image) }) {
            return .file(picture)
        }
        let contents = types.filter { !$0.conforms(to: .url) && !$0.conforms(to: .directory) }
        guard let content = contents.first(where: { $0.conforms(to: .data) }) ?? (onDisk ? contents.first : nil) else {
            return .skip
        }
        if onDisk { return .file(content) }
        let hasWords = types.contains { $0.conforms(to: .text) || $0.conforms(to: .url) }
        return hasWords ? .skip : .file(content)
    }

    static func isOnDisk(_ provider: NSItemProvider) -> Bool {
        provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            || !provider.registeredTypeIdentifiers(fileOptions: [.openInPlace]).isEmpty
    }

    static func plan(for provider: NSItemProvider) -> Plan {
        plan(for: provider.registeredContentTypes, onDisk: isOnDisk(provider))
    }

    /// in the drop's order, beside the names of those that could not be read
    @MainActor
    static func attachments(from providers: [NSItemProvider]) async -> (attachments: [PickedAttachment], unreadable: [String]) {
        var attachments: [PickedAttachment] = []
        var unreadable: [String] = []
        for provider in providers {
            guard case .file(let type) = plan(for: provider) else { continue }
            do {
                attachments.append(try await attachment(from: provider, type: type))
            } catch {
                unreadable.append(provider.suggestedName ?? "")
            }
        }
        return (attachments, unreadable)
    }

    static func name(suggested: String?, original: String, type: UTType) -> String {
        guard let suggested, !suggested.isEmpty else { return original }
        guard (suggested as NSString).pathExtension.isEmpty else { return suggested }
        let ext = (original as NSString).pathExtension
        let suffix = ext.isEmpty ? type.preferredFilenameExtension : ext
        return suffix.map { "\(suggested).\($0)" } ?? suggested
    }

    /// made in the provider's handler, off the main thread: the app's own copy, as the system deletes
    /// its copy once the handler returns; heic goes as jpeg and tiff as png, as the picker and a paste send them
    @MainActor
    private static func attachment(from provider: NSItemProvider, type: UTType) async throws -> PickedAttachment {
        let suggestedName = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(for: type, openInPlace: false) { url, _, error in
                guard let url else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                    return
                }
                do {
                    let ext = url.pathExtension.isEmpty ? (type.preferredFilenameExtension ?? "bin") : url.pathExtension
                    let copy = FileManager.default.temporaryDirectory
                        .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: false)
                        .appendingPathExtension(ext)
                    try FileManager.default.copyItem(at: url, to: copy)
                    let fileName = name(suggested: suggestedName, original: url.lastPathComponent, type: type)
                    continuation.resume(returning: try attachment(copy, name: fileName, type: type))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func attachment(_ url: URL, name: String, type: UTType) throws -> PickedAttachment {
        do {
            if type.conforms(to: .heic) || type.conforms(to: .heif) {
                let readable = try PhotoAttachmentImport(url: url, originalFilename: name, uniformTypeIdentifier: type.identifier).readableEverywhere()
                return try PickedAttachment.file(readable.url, name: readable.originalFilename, declaredMIME: readable.mediaType, temporary: true)
            }
            if type.conforms(to: .tiff) {
                let png = try pngInstead(of: url)
                let pngName = ((name as NSString).deletingPathExtension as NSString).appendingPathExtension("png") ?? name
                return try PickedAttachment.file(png, name: pngName, declaredMIME: "image/png", temporary: true)
            }
            return try PickedAttachment.file(url, name: name, declaredMIME: type.preferredMIMEType, temporary: true)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private static func pngInstead(of url: URL) throws -> URL {
        let tiff = try Data(contentsOf: url)
        guard let png = ComposerPaste.imageData(tiff, from: UTType.tiff.identifier, as: "image/png") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let pngURL = url.deletingPathExtension().appendingPathExtension("png")
        try png.write(to: pngURL, options: .atomic)
        try? FileManager.default.removeItem(at: url)
        return pngURL
    }
}

/// the chat as a drop target: lit while something it takes is over it
struct ChatDropTarget: DropDelegate {
    @Binding var isTargeted: Bool
    /// empty where the chat takes no file now
    let offeredTypes: [UTType]
    let onDrop: ([NSItemProvider]) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        !offeredTypes.isEmpty && info.hasItemsConforming(to: offeredTypes)
    }

    func dropEntered(info: DropInfo) {
        guard validateDrop(info: info) else { return }
        withAnimation(.easeOut(duration: SharedStyle.Motion.slow)) { isTargeted = true }
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? {
        DropProposal(operation: .copy)
    }

    func dropExited(info _: DropInfo) {
        withAnimation(.easeOut(duration: SharedStyle.Motion.slow)) { isTargeted = false }
    }

    func performDrop(info: DropInfo) -> Bool {
        withAnimation(.easeOut(duration: SharedStyle.Motion.slow)) { isTargeted = false }
        guard validateDrop(info: info) else { return false }
        let providers = info.itemProviders(for: [.item])
        guard !providers.isEmpty else { return false }
        onDrop(providers)
        return true
    }
}
