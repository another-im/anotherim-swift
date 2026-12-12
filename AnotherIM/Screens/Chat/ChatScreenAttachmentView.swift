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
