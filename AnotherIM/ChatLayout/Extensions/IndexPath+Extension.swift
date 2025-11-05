import Foundation

extension IndexPath {
    var itemPath: ChatItemPath {
        ChatItemPath(for: self)
    }
}
