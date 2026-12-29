import Foundation

/// a message's words as a text file, for one too long to send (anotherim-js state/long-message.ts `textFile`)
extension TackyMessage {
    /// the same for the same words, so a second ask finds the first one's upload
    var asTextFileID: String {
        "words-\(rowID)-\(editedTimestamp)"
    }

    var asTextFile: PickedAttachment {
        let data = Data(body.utf8)
        return PickedAttachment(
            id: asTextFileID, source: .data(data), name: "message.txt", mime: "text/plain", size: Int64(data.count),
            caption: Self.textFileCaption(body), wordsSealed: !encryption.isEmpty
        )
    }

    var answeredID: String? {
        let id = raw["reply_to_id"].stringValue
        return id.isEmpty ? nil : id
    }

    var sendOptions: ChatSendOptions {
        ChatSendOptions(silent: raw["silent"].boolValue, spoiler: spoiler ? spoilerHint : nil)
    }

    /// shortened since it was refused, as far as the refusal tells
    var fitsTheServer: Bool {
        body.utf8.count <= LongMessage.room(under: LongMessage.limit(from: error))
    }

    /// the first line, cut at a word near 100 code points
    static func textFileCaption(_ body: String) -> String {
        let limit = 100
        let words = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = words.prefix { !$0.isNewline }.trimmingCharacters(in: .whitespaces)
        guard line.unicodeScalars.count > limit else { return line }
        var cut = ""
        var count = 0
        for character in line {
            count += character.unicodeScalars.count
            guard count <= limit else { break }
            cut.append(character)
        }
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > limit / 2 {
            cut = String(cut[..<space])
        }
        return cut.trimmingCharacters(in: .whitespaces) + "…"
    }
}
