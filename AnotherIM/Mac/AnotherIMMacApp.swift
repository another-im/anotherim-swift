import CTacky
import SwiftUI

/// The macOS app until the new shell (UI-REDESIGN.md, phase 1) replaces it:
/// one window, with the backend linked in -- `tacky_destroy` taken as a value
/// makes the linker resolve the archive's macOS slice.
@main
struct AnotherIMMacApp: App {
    private let backendLinked: Any = tacky_destroy

    var body: some Scene {
        WindowGroup {
            ContentUnavailableView(
                "another.im",
                systemImage: "bubble.left.and.bubble.right",
                description: Text(verbatim: "macOS")
            )
            .frame(minWidth: 480, minHeight: 320)
        }
    }
}
