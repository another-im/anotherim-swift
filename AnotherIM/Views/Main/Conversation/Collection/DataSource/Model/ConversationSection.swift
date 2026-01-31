import UIKit

struct ConversationSection: Hashable {
    var id: Int64
    var cells: [ConversationCell]
}

extension ConversationSection: DiffableSectionModel {
    typealias DiffID = Int64
    typealias Element = ConversationCell

    var diffID: Int64 { id }

    func isContentEqual(to other: ConversationSection) -> Bool {
        id == other.id
    }

    var elements: [ConversationCell] { cells }

    init(source: ConversationSection, elements: [ConversationCell]) {
        self.init(id: source.id, cells: elements)
    }
}
