import SwiftUI

// Type roles over Dynamic Type: each follows the reader's text size.
public extension Font {
    static let messageBody = Font.body
    static let messageMeta = Font.caption2
    static let senderName = Font.footnote.weight(.semibold)
    static let quoteAuthor = Font.footnote.weight(.semibold)
    static let quoteText = Font.footnote

    static let listTitle = Font.body.weight(.semibold)
    static let listPreview = Font.subheadline
    static let listMeta = Font.footnote
    static let badge = Font.caption2.bold()

    static let systemPill = Font.footnote
}
