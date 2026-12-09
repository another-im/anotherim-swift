import Combine
import SwiftUI

/// What the composer needs to record voice notes; `nil` hides the mic.
struct ComposerVoiceNotes {
    /// whether a call holds the microphone now
    let isInCall: @MainActor () -> Bool
    /// fires before the calls change: a call gone live stops a note under way (`VoiceRecorder.callsChanged`)
    var callChanges: ObservableObjectPublisher?
    /// the recorded file and its length in milliseconds (`ChatViewModel.sendVoiceNote`)
    let send: @MainActor (URL, Int64) async -> Void
}

/// The mic in Send's place while there is nothing to send (anotherim-js composer.ts `#micButton`): hold to
/// record, slide up to lock, slide left to throw away, let go to send. Held, it grows into the accent's round
/// with the padlock over it; locked, it is Send.
struct ChatVoiceButton: View {
    @ObservedObject var recorder: VoiceRecorder
    let isEnabled: Bool
    let column: CGFloat

    /// a finger is on it; reset by the system when the touch ends or is taken away, which `onEnded` alone misses
    @GestureState private var isTouching = false
    /// this touch already pressed the recorder
    @State private var pressed = false
    /// this touch came down on Send (a locked note's button), which sends on the lift
    @State private var pressedSend = false

    var body: some View {
        Image(systemName: recorder.isLocked ? "paperplane.fill" : "mic.fill")
            .font(SharedStyle.Fonts.glyph)
            .foregroundStyle(recorder.isRecording ? .white : (isEnabled ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive))
            .symbolVariant(recorder.isRecording ? .fill : .none)
            .frame(width: column, height: column)
            .background {
                if recorder.isRecording {
                    Circle().fill(SharedStyle.Colors.Elements.activeFill)
                }
            }
            .scaleEffect(recorder.phase == .recording(locked: false) ? 1.35 : 1)
            .animation(SharedStyle.Motion.bar, value: recorder.phase)
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                if recorder.phase == .recording(locked: false) {
                    lockHint
                }
            }
            // kept while a note records: taken away mid-hold, the touch would read as cancelled
            .gesture(hold, including: isEnabled || recorder.isRecording ? .all : .subviews)
            .onChange(of: isTouching) { _, touching in
                if !touching, pressed {
                    pressed = false
                    pressedSend = false
                    recorder.abandonPress()
                }
            }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityHint(recorder.isRecording ? "" : VoiceRecorder.holdHint)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { recorder.toggleHandsFree() }
    }

    private var hold: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouching) { _, touching, _ in touching = true }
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

    private var label: String {
        if recorder.isLocked { return String(localized: "Chat.voice.send", defaultValue: "Send the voice message") }
        if recorder.isRecording { return String(localized: "Chat.voice.recording", defaultValue: "Recording a voice message") }
        return String(localized: "Chat.voice.record", defaultValue: "Record a voice message")
    }

    /// the padlock the finger slides up to, rising with it
    private var lockHint: some View {
        VStack(spacing: SharedStyle.Space.x4) {
            Image(systemName: "lock")
            Image(systemName: "chevron.up")
                .font(SharedStyle.Fonts.caption2.weight(.semibold))
        }
        .font(SharedStyle.Fonts.callout)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
        .padding(.vertical, SharedStyle.Space.x12)
        .padding(.horizontal, SharedStyle.Space.x8)
        .kitGlass(in: Capsule())
        .offset(y: -(column + SharedStyle.Space.x24) - recorder.lift * SharedStyle.Space.x16)
        .opacity(0.6 + recorder.lift * 0.4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// In the field's place while a note records (anotherim-js `#recordingBar`): the red dot breathing, the time, and
/// how the gesture goes on, or that it records once locked.
struct ChatVoiceBar: View {
    @ObservedObject var recorder: VoiceRecorder

    @State private var breathes = false

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            Circle()
                .fill(SharedStyle.Colors.Status.red)
                .frame(width: SharedStyle.Space.x8 + SharedStyle.Space.x2, height: SharedStyle.Space.x8 + SharedStyle.Space.x2)
                .opacity(breathes ? 0.3 : 1)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: breathes)
                .onAppear { breathes = true }
                .accessibilityHidden(true)
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                Text(Self.elapsed(since: recorder.startedAt, now: context.date))
                    .font(SharedStyle.Fonts.body.monospacedDigit())
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            Text(recorder.isLocked
                ? String(localized: "Chat.voice.recording", defaultValue: "Recording a voice message")
                : String(localized: "Chat.voice.gestureHint", defaultValue: "Release to send, slide up to lock, slide away to cancel"))
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, SharedStyle.Space.x12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.field, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// `m:ss` since the recording began
    static func elapsed(since start: Date?, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start ?? now)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
