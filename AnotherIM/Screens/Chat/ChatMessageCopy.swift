import UIKit

/// What a message menu's Copy lines copy (anotherim-js chat-actions.ts `copyItems`, drafts.ts `copyText`): the words;
/// a row without words and without a picture, a file's name; the first address in the words as written, or a hidden link's; the picture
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
        link = hasWords ? Self.firstLink(in: body, spans: message.spans) : nil
        image = files.count == 1 && files[0].isImage && files[0].unreadable.isEmpty ? files[0] : nil
    }

    /// The first address the words lead to: one as written, or the one a hidden link's words stand for.
    static func firstLink(in body: String, spans: [TackyTypes.Span]) -> String? {
        let hidden = BodyLinks.spans(spans, in: body).first { $0.mark != .spoiler }
        let written = BodyLinks.addresses(in: body).first { address in !(hidden.map { $0.range.overlaps(address.range) } ?? false) }
        guard let hidden, case .link(let address) = hidden.mark, written.map({ hidden.range.lowerBound < $0.range.lowerBound }) ?? true else {
            return written.map { String(body[$0.range]) }
        }
        return address.absoluteString
    }

    static func put(_ text: String) {
        UIPasteboard.general.string = text
    }
}
