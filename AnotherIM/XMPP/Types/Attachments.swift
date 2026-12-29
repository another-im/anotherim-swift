import Foundation
import UniformTypeIdentifiers

// The app-side attachment vocabulary over the backend's `TackyAttachment`
// rows (Wire.swift). The backend owns the message and the share (the OOB or
// SIMS stanza, the OMEMO body, the row and every status); the app owns the
// bytes: the HTTPS GET and PUT, the XEP-0454 cipher and the on-disk cache
// (TACKY-MIGRATION.md §2, D5). Nothing here reaches the FFI crate any more.

/// What Preferences → Attachments says about fetching without being asked.
struct AttachmentAutomaticDownloadPolicy: Equatable, Sendable {
    let enabled: Bool
    let wifiMaximumByteCount: Int64
    let cellularMaximumByteCount: Int64
}

enum AttachmentAutomaticDownloadNetwork: Equatable, Sendable {
    case wifi
    case cellular
}

/// Where one attachment's bytes stand on this device.
enum AttachmentState: Equatable, Sendable {
    /// Nothing on disk; a tap (or the autofetch policy) starts a download.
    case notLoaded
    /// A download in flight; `fraction` is 0 until the size is known.
    case loading(fraction: Double)
    /// The plaintext file in the store, and a scaled JPEG preview of a
    /// picture or a video's poster when one could be made.
    case loaded(fileURL: URL, previewURL: URL?)
    /// The last download failed; the words are for the reader.
    case failed(String)

    var isLoaded: Bool {
        if case .loaded = self { return true }
        return false
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var fileURL: URL? {
        if case .loaded(let fileURL, _) = self { return fileURL }
        return nil
    }

    var previewURL: URL? {
        if case .loaded(_, let previewURL) = self { return previewURL }
        return nil
    }
}

/// An upload this client is carrying for a chat: asked for through
/// `AttachmentService.send`, listed by `pendingUploads`, reported by
/// `AttachmentEvent.upload`.
struct PendingUpload: Identifiable, Equatable, Sendable {
    let id: String
    /// The chat as `message` frames name it: a room's is `room@service?join`.
    let chat: String
    let name: String
    /// Bytes sent over bytes to send; 1 once the PUT is done.
    let fraction: Double
    /// Set once the upload failed; the row stays until retried or dismissed.
    let error: String?
    /// The upload has left the list: the share was sent, or it was dismissed.
    let finished: Bool
}

/// One change of `AttachmentService`'s state, for the screens.
///
/// A transfer event names the attachment by its `url` (the row's, so an
/// `aesgcm://` share is named by its `aesgcm://` form) and carries its new
/// state; `upload` is `nil`. An upload event carries the `PendingUpload`
/// and names it by `url == upload.id`; `state` mirrors it (`.loading` while
/// it goes, `.failed` when it did, `.notLoaded` once it is finished).
struct AttachmentEvent: Equatable, Sendable {
    let account: BareJID
    let url: String
    let state: AttachmentState
    let upload: PendingUpload?

    init(account: BareJID, url: String, state: AttachmentState) {
        self.account = account
        self.url = url
        self.state = state
        upload = nil
    }

    init(account: BareJID, upload: PendingUpload) {
        self.account = account
        url = upload.id
        if upload.finished {
            state = .notLoaded
        } else if let error = upload.error {
            state = .failed(error)
        } else {
            state = .loading(fraction: upload.fraction)
        }
        self.upload = upload
    }

    var isUpload: Bool {
        upload != nil
    }
}

/// A file the composer picked, ready for `AttachmentService.send`.
struct PickedAttachment: Identifiable, Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case file(URL)
        case data(Data)
    }

    let id: String
    let source: Source
    /// The file name the share will carry.
    let name: String
    /// A `type/subtype` media type, `application/octet-stream` when unknown.
    let mime: String
    /// The plaintext size in bytes.
    let size: Int64
    /// Words shown under the file, sent attached to it (XEP-0367).
    let caption: String?
    /// Set for a recorded voice note (`kind: "voice"`).
    let voiceDurationMilliseconds: Int64?
    /// The file is the app's own temporary copy, removed once sent.
    let temporary: Bool
    /// a message's own words as a file (`TackyMessage.asTextFile`), and whether they were encrypted; nil for any other file
    let wordsSealed: Bool?

    init(
        id: String = UUID().uuidString.lowercased(),
        source: Source,
        name: String,
        mime: String,
        size: Int64,
        caption: String? = nil,
        voiceDurationMilliseconds: Int64? = nil,
        temporary: Bool = false,
        wordsSealed: Bool? = nil
    ) {
        self.id = id
        self.source = source
        self.name = name
        self.mime = mime
        self.size = size
        self.caption = caption
        self.voiceDurationMilliseconds = voiceDurationMilliseconds
        self.temporary = temporary
        self.wordsSealed = wordsSealed
    }

    /// A file on disk; the size is read from it and the type from its
    /// declared type, its extension, or its first bytes.
    static func file(
        _ url: URL,
        name: String? = nil,
        declaredMIME: String? = nil,
        caption: String? = nil,
        voiceDurationMilliseconds: Int64? = nil,
        temporary: Bool
    ) throws -> PickedAttachment {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw AttachmentHTTPError.invalidSize }
        let fileName = AttachmentNaming.sanitizedName(name) ?? AttachmentNaming.sanitizedName(url.lastPathComponent) ?? "file"
        let mime = WebxdcRules.isFile(mime: "", name: fileName)
            ? WebxdcRules.mime : AttachmentMediaInspector.mediaType(forFileAt: url, declared: declaredMIME, name: fileName)
        return PickedAttachment(
            source: .file(url),
            name: AttachmentNaming.name(fileName, mediaType: mime),
            mime: mime,
            size: size,
            caption: caption,
            voiceDurationMilliseconds: voiceDurationMilliseconds,
            temporary: temporary
        )
    }

    /// Bytes already in memory (a pasted picture, a camera capture).
    static func data(_ data: Data, name: String, declaredMIME: String? = nil, caption: String? = nil) -> PickedAttachment {
        let fileName = AttachmentNaming.sanitizedName(name) ?? "file"
        let mime = WebxdcRules.isFile(mime: "", name: fileName)
            ? WebxdcRules.mime : AttachmentMediaInspector.mediaType(for: data, declared: declaredMIME, name: fileName)
        return PickedAttachment(
            source: .data(data),
            name: AttachmentNaming.name(fileName, mediaType: mime),
            mime: mime,
            size: Int64(data.count),
            caption: caption
        )
    }

    var fileURL: URL? {
        if case .file(let url) = source { return url }
        return nil
    }

    var isVoiceNote: Bool {
        voiceDurationMilliseconds != nil
    }

    var isImage: Bool {
        mime.hasPrefix("image/")
    }

    var isVideo: Bool {
        mime.hasPrefix("video/")
    }

    /// an app for the chat, sent so that it runs there
    var isWebxdc: Bool {
        WebxdcRules.isFile(mime: mime, name: name)
    }
}

/// The bytes of a loaded attachment with the name and type a share sheet needs.
struct AttachmentContent: Sendable {
    let data: Data
    let name: String
    let mediaType: String
}

/// What the XEP-0454 fragment of an `aesgcm://` URL carries.
struct AttachmentShareSecret: Equatable, Sendable {
    /// 12 bytes from every current client, 16 from some older ones.
    let iv: Data
    /// Always the trailing 32 bytes of the fragment.
    let key: Data

    static let keyByteCount = 32
    static let ivByteCount = 12
    static let tagByteCount = 16
}

/// Names and media types, as the FFI crate used to normalise them.
enum AttachmentNaming {
    static let mediaTypeMaximumLength = 255

    /// The last path component with control characters and separators taken
    /// out; `nil` when nothing usable is left.
    static func sanitizedName(_ value: String?) -> String? {
        guard let value else { return nil }
        // Not `URL(fileURLWithPath:)`: an empty path there is the working directory.
        let component = String(value.split(separator: "/").last ?? "")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .unicodeScalars
            .filter { !CharacterSet.controlCharacters.contains($0) }
            .map(String.init)
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !component.isEmpty, component != ".", component != ".." else { return nil }
        return shortened(component)
    }

    /// below the file system's 255 bytes a name may have
    static let nameMaximumBytes = 200

    /// cut to `nameMaximumBytes` at a character, its extension kept when it is a short one; counted decomposed,
    /// as a file's path may be
    static func shortened(_ name: String) -> String {
        func bytes(_ text: String) -> Int { text.decomposedStringWithCanonicalMapping.utf8.count }
        guard bytes(name) > nameMaximumBytes else { return name }
        let pathExtension = (name as NSString).pathExtension
        let suffix = pathExtension.isEmpty || bytes(pathExtension) > 16 ? "" : "." + pathExtension
        let stem = suffix.isEmpty ? name : (name as NSString).deletingPathExtension
        var kept = ""
        var count = bytes(suffix)
        for character in stem {
            count += bytes(String(character))
            guard count <= nameMaximumBytes else { break }
            kept.append(character)
        }
        return kept + suffix
    }

    /// `type/subtype`, lowercased, parameters dropped; `nil` when it is not one.
    static func normalizedMediaType(_ value: String?) -> String? {
        guard let value else { return nil }
        guard !value.contains("\r"), !value.contains("\n") else { return nil }
        let normalized = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .trimmingCharacters(in: .whitespaces)
        guard normalized.utf8.count <= mediaTypeMaximumLength else { return nil }
        let parts = normalized.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(isMediaTypeByte) }) else {
            return nil
        }
        return normalized
    }

    /// The name with an extension that matches the media type, when the
    /// type is known and the name has none (or a `.bin`).
    static func name(_ current: String, mediaType: String) -> String {
        guard let fileExtension = UTType(mimeType: mediaType)?.preferredFilenameExtension else {
            return current
        }
        let path = current as NSString
        let currentExtension = path.pathExtension.lowercased()
        guard !currentExtension.isEmpty else {
            return current + "." + fileExtension
        }
        guard currentExtension == "bin" else { return current }
        return path.deletingPathExtension + "." + fileExtension
    }

    /// The name a row shows and a saved copy gets: the share's own, else the
    /// URL's last component, else one made from the media type (the share's
    /// unless one is given, say from the downloaded bytes).
    static func displayName(for attachment: TackyAttachment, mediaType: String? = nil) -> String {
        if let declared = sanitizedName(attachment.name) {
            return declared
        }
        if let remote = sanitizedName(attachment.httpsURL?.lastPathComponent),
           !(remote as NSString).pathExtension.isEmpty
        {
            return remote
        }
        let mediaType = mediaType ?? self.mediaType(for: attachment)
        let fileExtension = UTType(mimeType: mediaType)?.preferredFilenameExtension ?? "bin"
        return "attachment." + fileExtension
    }

    /// The share's media type, else one from the URL's extension, else octet-stream.
    static func mediaType(for attachment: TackyAttachment) -> String {
        if let declared = normalizedMediaType(attachment.mime) {
            return declared
        }
        let nameExtension = (attachment.name as NSString).pathExtension
        if !nameExtension.isEmpty, let named = UTType(filenameExtension: nameExtension)?.preferredMIMEType {
            return named
        }
        if let fileExtension = attachment.httpsURL?.pathExtension, !fileExtension.isEmpty,
           let fromURL = UTType(filenameExtension: fileExtension)?.preferredMIMEType
        {
            return fromURL
        }
        switch attachment.type {
        case "image": return "image/jpeg"
        case "video": return "video/mp4"
        case "audio": return "audio/mp4"
        default: return "application/octet-stream"
        }
    }

    private static func isMediaTypeByte(_ character: Character) -> Bool {
        character.isASCII
            && (character.isLetter
                || character.isNumber
                || "!#$&^_.+-".contains(character))
    }
}

extension TackyAttachment {
    /// A `data:` URI's bytes (the XEP-0264 thumbnail the sender inlined), or `nil`.
    var thumbData: Data? {
        AttachmentDataURI.decode(thumb)?.data
    }

    /// Whether the app will fetch this URL at all (`https://` or `aesgcm://`).
    var isFetchable: Bool {
        guard let url = httpsURL, let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "https"
    }

    /// `details` and, where it is so, "Name unconfirmed": "2.4 MB · Name unconfirmed".
    func nameNoted(_ details: String) -> String {
        guard nameUnconfirmed else { return details }
        let note = String(localized: "Chat.Attachments.nameUnconfirmed", defaultValue: "Name unconfirmed")
        return details.isEmpty ? note : details + " · " + note
    }

    var nameHelp: String {
        nameUnconfirmed ? String(localized: "Chat.Attachments.nameUnconfirmed.help", defaultValue: "A server on the way could have changed this name") : ""
    }

    /// The width over the height the sender declared, or `nil`.
    var declaredAspectRatio: CGFloat? {
        guard thumbWidth > 0, thumbHeight > 0 else { return nil }
        return CGFloat(thumbWidth) / CGFloat(thumbHeight)
    }
}

/// `data:<type>;base64,<bytes>` in both directions.
enum AttachmentDataURI {
    static func decode(_ uri: String) -> (mediaType: String, data: Data)? {
        guard uri.lowercased().hasPrefix("data:"), let comma = uri.firstIndex(of: ",") else { return nil }
        let header = uri[uri.index(uri.startIndex, offsetBy: 5) ..< comma]
        let payload = String(uri[uri.index(after: comma)...])
        let parts = header.split(separator: ";").map(String.init)
        let mediaType = parts.first.flatMap { AttachmentNaming.normalizedMediaType($0) } ?? "text/plain"
        if parts.contains(where: { $0.lowercased() == "base64" }) {
            guard let data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters) else { return nil }
            return (mediaType, data)
        }
        guard let text = payload.removingPercentEncoding, let data = text.data(using: .utf8) else { return nil }
        return (mediaType, data)
    }

    static func encode(_ data: Data, mediaType: String) -> String {
        "data:\(mediaType);base64,\(data.base64EncodedString())"
    }
}
