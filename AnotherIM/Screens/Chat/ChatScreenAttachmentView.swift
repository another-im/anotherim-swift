import Photos
import SwiftUI
import UIKit

// what a file in a chat needs beside its bubble (AnotherIM/UI/Chat/ChatAttachment.swift): the share sheet, the
// Photos library, the words for sizes and lengths

/// The system share sheet over file URLs.
struct AttachmentShareSheet: UIViewControllerRepresentable {
    let items: [URL]

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}

/// Saving a picture or a video to the Photos library.
enum AttachmentPhotoSaver {
    static func save(_ fileURL: URL, isVideo: Bool) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw XMPPError(.unsupported, String(localized: "Chat.Attachments.photosDenied", defaultValue: "Allow access to Photos in Settings to save"))
        }
        try await PHPhotoLibrary.shared().performChanges {
            let request = isVideo
                ? PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
                : PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
            // dated when saved, so it is at the end of the library, not where it was taken
            request?.creationDate = .now
        }
    }
}

/// Save of a picture or a video, and on the mac of any file, by its route (`AttachmentSaveRoute`): the words to
/// show once it is saved, none when the save panel was cancelled
@MainActor
enum AttachmentSaver {
    static func save(_ fileURL: URL, name: String, isVideo: Bool, from presenter: UIViewController? = nil) async throws -> String? {
        guard AttachmentSaveRoute.of(isMedia: true) == .folder else {
            try await AttachmentPhotoSaver.save(fileURL, isVideo: isVideo)
            return String(localized: "Chat.Attachments.savedToPhotos", defaultValue: "Saved to Photos")
        }
        guard let folder = try await AttachmentFolderSaver.save(fileURL, name: name, from: presenter) else { return nil }
        return String(localized: "Chat.Attachments.savedToFolder", defaultValue: "Saved to \(folder.lastPathComponent)")
    }

    /// Save all of a message's files: on the phone its pictures and videos to Photos and the other files through one
    /// export to Files, on the mac every file through one save panel; the words to show, none when nothing was saved
    static func saveAll(_ files: [Saved], from presenter: UIViewController? = nil) async throws -> String? {
        let toPhotos = AttachmentSaveRoute.of(isMedia: true) == .photos
        let media = toPhotos ? files.filter(\.isMedia) : []
        let others = toPhotos ? files.filter { !$0.isMedia } : files
        for file in media {
            try await AttachmentPhotoSaver.save(file.url, isVideo: file.isVideo)
        }
        let folder = others.isEmpty ? nil : try await AttachmentFolderSaver.save(others.map { ($0.url, $0.name) }, from: presenter)
        switch (media.isEmpty, folder) {
        case (true, nil): return nil

        case (false, nil): return String(localized: "Chat.Attachments.savedToPhotos", defaultValue: "Saved to Photos")

        case (true, let folder?): return String(localized: "Chat.Attachments.savedToFolder", defaultValue: "Saved to \(folder.lastPathComponent)")

        case (false, let folder?):
            return String(localized: "Chat.Attachments.savedToPhotosAndFolder", defaultValue: "Saved to Photos and \(folder.lastPathComponent)")
        }
    }

    /// a file in hand for Save all
    struct Saved {
        let url: URL
        let name: String
        let isMedia: Bool
        let isVideo: Bool
    }
}

/// Where Save puts a file: on the phone a picture or a video in Photos and any other file through the share sheet
/// (it has Save to Files); on the mac every file goes to a folder the save panel asks for, as Telegram does there
enum AttachmentSaveRoute: Equatable {
    case photos
    case folder
    case share

    static func of(isMedia: Bool, isMac: Bool = ProcessInfo.processInfo.isMacCatalystApp) -> Self {
        if isMac { return .folder }
        return isMedia ? .photos : .share
    }
}

/// Saving a file to a folder through the system's save panel (on the mac the Finder's), under the file's own name:
/// opened where the last save went, Downloads the first time, as Telegram Desktop's Save As does.
@MainActor
enum AttachmentFolderSaver {
    private static let lastFolderKey = "AttachmentFolderSaver.lastFolder"
    private static var pending: Delegate?

    /// the folder the file went to, nil when the panel was cancelled
    static func save(_ fileURL: URL, name: String, from presenter: UIViewController? = nil) async throws -> URL? {
        try await save([(fileURL, name)], from: presenter)
    }

    /// several files through one panel, two of one name told apart as the Finder does ("photo 2.jpg")
    static func save(_ files: [(url: URL, name: String)], from presenter: UIViewController? = nil) async throws -> URL? {
        let names = distinct(files.map(\.name))
        let named = try zip(files, names).map { try copy($0.url, named: $1) }
        let copies = zip(files, named).filter { $0.url != $1 }.map { $1.deletingLastPathComponent() }
        guard let front = presenter ?? KitMenuCover.front(of: nil) else { return nil }
        let picker = UIDocumentPickerViewController(forExporting: named, asCopy: true)
        picker.directoryURL = startFolder
        picker.shouldShowFileExtensions = true
        return await withCheckedContinuation { continuation in
            let delegate = Delegate { picked in
                pending = nil
                for copy in copies {
                    try? FileManager.default.removeItem(at: copy)
                }
                let folder = picked?.deletingLastPathComponent()
                if let folder { UserDefaults.standard.set(folder.path, forKey: lastFolderKey) }
                continuation.resume(returning: folder)
            }
            pending = delegate
            picker.delegate = delegate
            front.present(picker, animated: true)
        }
    }

    /// the last folder a file went to while it is there, else the user's Downloads, not the sandbox's own
    static var startFolder: URL {
        if let path = UserDefaults.standard.string(forKey: lastFolderKey), FileManager.default.fileExists(atPath: path) {
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(filePath: home, directoryHint: .isDirectory).appending(path: "Downloads", directoryHint: .isDirectory)
    }

    /// names as given, a repeated one numbered from 2 before its extension; an empty name stays empty
    static func distinct(_ names: [String]) -> [String] {
        var taken = Set<String>()
        return names.map { name in
            guard !name.isEmpty else { return name }
            let stem = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            var candidate = name
            var number = 2
            while taken.contains(candidate.lowercased()) {
                candidate = ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)"
                number += 1
            }
            taken.insert(candidate.lowercased())
            return candidate
        }
    }

    /// the cached file under the name it was sent with, in a folder of its own, when the cache keeps another name
    static func copy(_ fileURL: URL, named name: String) throws -> URL {
        let name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard !name.isEmpty, name != fileURL.lastPathComponent else { return fileURL }
        let folder = FileManager.default.temporaryDirectory.appending(path: "save-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let named = folder.appending(path: name)
        try FileManager.default.copyItem(at: fileURL, to: named)
        return named
    }

    @MainActor
    private final class Delegate: NSObject, UIDocumentPickerDelegate {
        let done: (URL?) -> Void

        init(done: @escaping (URL?) -> Void) {
            self.done = done
        }

        func documentPicker(_: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            done(urls.first)
        }

        func documentPickerWasCancelled(_: UIDocumentPickerViewController) {
            done(nil)
        }
    }
}

enum AttachmentFormatting {
    static func byteCount(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    /// "1.2 MB / 4 MB" while it loads
    static func progress(_ fraction: Double, of total: Int64) -> String {
        "\(byteCount(Int64(Double(total) * min(1, max(0, fraction))))) / \(byteCount(total))"
    }

    /// `m:ss`, or `h:mm:ss` past an hour.
    static func duration(milliseconds: Int64) -> String {
        let totalSeconds = Int(max(0, milliseconds) / 1000)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    static func iconName(mediaType: String) -> String {
        let mediaType = mediaType.lowercased()
        if mediaType.hasPrefix("image/") { return "photo.fill" }
        if mediaType.hasPrefix("video/") { return "video.fill" }
        if mediaType.hasPrefix("audio/") { return "waveform" }
        if mediaType == WebxdcRules.mime { return "square.grid.2x2.fill" }
        if mediaType == "application/pdf" { return "doc.richtext.fill" }
        if mediaType.hasPrefix("text/") { return "doc.text.fill" }
        if mediaType.contains("zip") || mediaType.contains("compressed") { return "doc.zipper" }
        return "doc.fill"
    }
}

/// A file URL as a sheet item.
struct AttachmentFileItem: Identifiable, Equatable, Sendable {
    let url: URL

    var id: String { url.absoluteString }
}

extension EnvironmentValues {
    /// the open chat, for a picture's Show in Chat
    @Entry var chatForGoto: ChatViewModel?
}
