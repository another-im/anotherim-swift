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

/// The mic in Send's place while the field is empty (anotherim-js
/// `views/composer.ts` `#micButton`): hold to record, slide up to lock,
/// slide left to cancel, let go to send; locked, it is Send itself.
struct VoiceRecordButton: View {
    @ObservedObject var recorder: VoiceRecorder
    let isEnabled: Bool

    /// True while a finger is on the button; reset by the system when the
    /// touch ends or is taken away, which `onEnded` alone does not report.
    @GestureState private var isTouching = false
    /// Whether this touch already pressed the recorder.
    @State private var pressed = false
    /// Whether this touch came down on Send (a locked note's button), which
    /// sends on the lift, not the touch that locked it.
    @State private var pressedSend = false

    var body: some View {
        Image(systemName: iconName)
            .font(SharedStyle.Fonts.icon)
            .foregroundStyle(foreground)
            .symbolRenderingMode(.monochrome)
            .composerGlyphFrame()
            .padding(SharedStyle.Composer.buttonPadding)
            .background(
                recorder.isRecording ? SharedStyle.Colors.Status.red : Color.clear,
                in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.medium)
            )
            .materialBackground()
            .scaleEffect(recorder.phase == .recording(locked: false) ? 1.2 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: recorder.phase)
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                if recorder.phase == .recording(locked: false) {
                    lockHint
                }
            }
            // Kept while a note records: taken away mid-hold, the touch would
            // read as cancelled and throw the note away.
            .gesture(holdGesture, including: isEnabled || recorder.isRecording ? .all : .subviews)
            .onChange(of: isTouching) { _, touching in
                // Gone without `onEnded`: the system cancelled the touch.
                if !touching, pressed {
                    pressed = false
                    pressedSend = false
                    recorder.abandonPress()
                }
            }
            .accessibilityElement()
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint(recorder.isRecording ? "" : VoiceRecorder.holdHint)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                recorder.toggleHandsFree()
            }
    }

    private var holdGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouching) { _, touching, _ in
                touching = true
            }
            .onChanged { value in
                if pressed {
                    recorder.drag(value.translation)
                } else {
                    pressed = true
                    pressedSend = recorder.isLocked
                    recorder.press()
                }
            }
            .onEnded { _ in
                pressed = false
                recorder.release(fromSend: pressedSend)
                pressedSend = false
            }
    }

    private var iconName: String {
        recorder.isLocked ? "paperplane.fill" : (recorder.isRecording ? "mic.fill" : "mic")
    }

    private var foreground: Color {
        if recorder.isRecording { return SharedStyle.Colors.Text.white }
        return isEnabled ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive
    }

    private var accessibilityLabel: String {
        if recorder.isLocked {
            return String(localized: "Chat.voice.send", defaultValue: "Send the voice message")
        }
        if recorder.isRecording {
            return String(localized: "Chat.voice.recording", defaultValue: "Recording a voice message")
        }
        return String(localized: "Chat.voice.record", defaultValue: "Record a voice message")
    }

    /// Over the held button: the padlock it slides up to, rising with the finger.
    private var lockHint: some View {
        VStack(spacing: 2) {
            Image(systemName: "lock")
            Image(systemName: "chevron.up")
        }
        .font(SharedStyle.Fonts.body4)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
        .padding(SharedStyle.Padding.small)
        .materialBackground()
        .offset(y: -56 - recorder.lift * 16)
        .opacity(0.6 + recorder.lift * 0.4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Over the field while a note records: a red dot, the time, and how the
/// gesture goes on (anotherim-js `#recordingBar`).
struct VoiceRecordingBar: View {
    @ObservedObject var recorder: VoiceRecorder

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.medium) {
            Circle()
                .fill(SharedStyle.Colors.Status.red)
                .frame(width: 10, height: 10)
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                Text(Self.elapsed(since: recorder.startedAt, now: context.date))
                    .font(SharedStyle.Fonts.body2)
                    .monospacedDigit()
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            Text(
                recorder.isLocked
                    ? String(localized: "Chat.voice.recording", defaultValue: "Recording a voice message")
                    : String(localized: "Chat.voice.gestureHint", defaultValue: "Release to send, slide up to lock, slide away to cancel")
            )
            .font(SharedStyle.Fonts.body4)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SharedStyle.Padding.medium)
        .padding(.vertical, SharedStyle.Padding.small)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .materialBackground()
        .accessibilityElement(children: .combine)
    }

    /// `m:ss` since the recording began.
    static func elapsed(since start: Date?, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start ?? now)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

extension View {
    /// A composer button's glyph in one square (`SharedStyle.Composer.glyphSide`),
    /// so the bar keeps its height whichever glyph stands there.
    func composerGlyphFrame() -> some View {
        modifier(ComposerGlyphFrame())
    }
}

/// The square grows with Dynamic Type on the iPhone and iPad as the glyph
/// in it does (`Fonts.icon`, relative to title3): at a larger size a fixed
/// square left the glyph spilling over its neighbours.
private struct ComposerGlyphFrame: ViewModifier {
    @ScaledMetric(relativeTo: .title3) private var scaledSide = SharedStyle.Composer.glyphSide

    func body(content: Content) -> some View {
        let side = SharedStyle.Fonts.element(TextScale.followsDynamicType ? scaledSide : SharedStyle.Composer.glyphSide)
        content.frame(width: side, height: side)
    }
}
