import Foundation

enum MessageAttachment: String, CaseIterable {
    case media
    case file

    var title: String {
        switch self {
        case .media:
            return L10n.AttachmentPicker.Kind.media
            
        case .file:
            return L10n.AttachmentPicker.Kind.file
        }
    }

    var systemImage: String {
        switch self {
        case .media: return "photo.on.rectangle"
        case .file: return "doc"
        }
    }
}
