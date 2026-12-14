import UIKit

/// What a message menu's Copy lines copy (anotherim-js chat-actions.ts `copyItems`, drafts.ts `copyText`): the words;
/// a row without words and without a picture, a file's name; the first address in the words as written; the picture
/// of a message of one
struct ChatMessageCopy {
    /// "Copy text" for words, "Copy" for what stands for a row without them; nil: no such line
    let text: String?
    let hasWords: Bool
    let link: String?
    let image: TackyAttachment?

    init(_ message: TackyMessage) {
        let body = message.body
        let files = message.attachments.filter { !$0.url.isEmpty && !$0.isSticker }
        guard !message.retracted else {
            (text, hasWords, link, image) = (nil, false, nil, nil)
            return
        }
        if message.isSticker {
            // the sticker's word, an emoji most often
            (text, hasWords, link, image) = (body.isEmpty ? nil : body, false, nil, nil)
            return
        }
        hasWords = !body.isEmpty
        let pictured = files.contains(where: \.isImage)
        if hasWords {
            text = body
        } else if !pictured, let name = files.first?.name, !name.isEmpty {
            text = name
        } else {
            text = nil
        }
        link = hasWords ? BodyLinks.addresses(in: body).first.map { String(body[$0.range]) } : nil
        image = files.count == 1 && files[0].isImage && files[0].unreadable.isEmpty ? files[0] : nil
    }

    static func put(_ text: String) {
        UIPasteboard.general.string = text
    }
}
