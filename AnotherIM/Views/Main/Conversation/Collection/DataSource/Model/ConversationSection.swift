import UIKit
import DifferenceKit

struct ConversationSection: Hashable {    
    var id: Int
    let date: Date
    var cells: [ConversationCell]
}

extension ConversationSection: DifferentiableSection {
    var differenceIdentifier: Int {
        id
    }

    func isContentEqual(to source: ConversationSection) -> Bool {
        id == source.id
    }

    var elements: [ConversationCell] {
        cells
    }

    init<C: Swift.Collection>(source: ConversationSection, elements: C) where C.Element == ConversationCell {
        self.init(id: source.id, date: source.date, cells: Array(elements))
    }
}
