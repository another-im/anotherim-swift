import SwiftUI

public extension View {
    /// The letter a section shows in the list's index, on iOS 26 and later.
    @ViewBuilder
    func sectionIndex(_ letter: String) -> some View {
        if #available(iOS 26, macOS 26, *) {
            sectionIndexLabel(Text(verbatim: letter))
        } else {
            self
        }
    }

    /// The index at the list's edge, on iOS 26 and later; the Mac has none.
    @ViewBuilder
    func sectionIndexShown() -> some View {
        #if os(iOS)
        if #available(iOS 26, *) {
            listSectionIndexVisibility(.visible)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
