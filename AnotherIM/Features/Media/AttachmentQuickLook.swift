import Foundation
import UniformTypeIdentifiers

/// What Quick Look may draw: a file someone sent keeps its own name, and a page (html, svg, a web archive) would
/// be drawn with its code; those go to the share sheet.
enum AttachmentQuickLook {
    private static let kinds: [UTType] = [.pdf, .spreadsheet, .presentation, .plainText, .audio, .movie, .image]
    private static let wordKinds: [UTType] = ["com.microsoft.word.doc", "org.openxmlformats.wordprocessingml.document"].compactMap { UTType($0) }

    static func opens(_ file: URL) -> Bool {
        guard let kind = UTType(filenameExtension: file.pathExtension), !kind.conforms(to: .svg) else { return false }
        return (kinds + wordKinds).contains { kind.conforms(to: $0) }
    }
}
