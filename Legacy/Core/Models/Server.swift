import SwiftUI

struct Server: Equatable {
    let serverId: String
    let name: String
}

extension Server: UniversalInputSelectionElement {
    var id: String { serverId }
    var text: String? { name }
    var icon: Image? { nil }
}
