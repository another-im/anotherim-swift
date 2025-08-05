import SwiftUI

struct Account: Equatable {
    let bareJidStr: String
    var isActive: Bool
}

extension Account: UniversalInputSelectionElement {
    var id: String { bareJidStr }
    var text: String? { bareJidStr }
    var icon: Image? { nil }
}
