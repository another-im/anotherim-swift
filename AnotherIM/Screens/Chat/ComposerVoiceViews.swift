import Combine
import SwiftUI

/// What the composer needs to record voice notes; `nil` hides the mic.
struct ComposerVoiceNotes {
    /// Whether a call holds the microphone now.
    let isInCall: @MainActor () -> Bool
    /// Fires before the calls change (`CallsModel.objectWillChange`): a
    /// call gone live stops a note under way (`VoiceRecorder.callsChanged`).
    var callChanges: ObservableObjectPublisher?
    /// The recorded file and its length in milliseconds (ChatViewModel.sendVoiceNote).
    let send: @MainActor (URL, Int64) async -> Void
}

extension View {
    /// A composer button's glyph in one square (`SharedStyle.Composer.glyphSide`),
    /// so the bar keeps its height whichever glyph stands there.
    func composerGlyphFrame() -> some View {
        modifier(ComposerGlyphFrame())
    }
}

/// The square grows with Dynamic Type on the iPhone and iPad as the glyph
/// in it does (`Fonts.glyph`, title3): at a larger size a fixed
/// square left the glyph spilling over its neighbours.
private struct ComposerGlyphFrame: ViewModifier {
    @ScaledMetric(relativeTo: .title3) private var scaledSide = SharedStyle.Composer.glyphSide

    func body(content: Content) -> some View {
        let side = TextScale.followsDynamicType ? scaledSide : SharedStyle.Fonts.element(SharedStyle.Composer.glyphSide)
        content.frame(width: side, height: side)
    }
}
