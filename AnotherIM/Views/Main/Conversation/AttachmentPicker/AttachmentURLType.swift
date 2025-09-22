import Foundation

/// We pass URL to file when taking photo, video, or sharing a file. This enum allows us to know what is underlying type for the fileURL
enum AttachmentURLType {
    case photo(url: URL)
    case video(url: URL)
    case file(urls: [URL])
}
