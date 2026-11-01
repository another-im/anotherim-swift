import AnotherComponents
import AnotherDesign
import CTacky
import SwiftUI
import TranscriptSpikeUI

/// The macOS app until the new shell (UI-REDESIGN.md, phase 1) replaces it:
/// one window, with the backend linked in -- `tacky_destroy` taken as a value
/// makes the linker resolve the archive's macOS slice.
@main
struct AnotherIMMacApp: App {
    private let backendLinked: Any = tacky_destroy

    var body: some Scene {
        WindowGroup {
            if UserDefaults.standard.bool(forKey: "TranscriptSpike") {
                TranscriptSpikeView()
                    .frame(minWidth: 480, minHeight: 600)
            } else if UserDefaults.standard.bool(forKey: "ComponentGallery") {
                ComponentGallery()
                    .frame(minWidth: 480, minHeight: 1100)
            } else {
                DesignGallery()
                    .frame(minWidth: 480, minHeight: 600)
            }
        }
    }
}
