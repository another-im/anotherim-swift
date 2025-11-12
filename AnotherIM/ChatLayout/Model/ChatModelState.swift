import Foundation

enum ChatModelState: Hashable, CaseIterable, Sendable {
    case beforeUpdate
    case afterUpdate
}
