import UIKit

struct ConversationSection: Hashable {
    var id: Int
    var cells: [ConversationCell]
}

// MARK: - DiffableSectionModel

extension ConversationSection: DiffableSectionModel {
    typealias DiffID = Int
    typealias Element = ConversationCell

    var diffID: Int { id }

    func isContentEqual(to other: ConversationSection) -> Bool {
        id == other.id
    }

    var elements: [ConversationCell] {
        cells
    }

    init(source: ConversationSection, elements: [ConversationCell]) {
        self.init(id: source.id, cells: elements)
    }
}
