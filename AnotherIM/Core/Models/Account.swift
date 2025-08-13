import SwiftUI

struct Account: Equatable {
    let bareJidStr: String
    let password: String
    let isActive: Bool

    // TODO: For future: avoid storing keys in memory
    let opKey: String
    let omemoDbKey: String
}

extension Account: UniversalInputSelectionElement {
    var id: String { bareJidStr }
    var text: String? { bareJidStr }
    var icon: Image? { nil }
}
