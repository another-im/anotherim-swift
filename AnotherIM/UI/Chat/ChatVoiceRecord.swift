import SwiftUI

/// The mic in Send's place while the field is empty (anotherim-js
/// `views/composer.ts` `#micButton`): hold to record, slide up to lock,
/// slide left to cancel, let go to send; locked, it is Send itself.
struct VoiceRecordButton: View {
    @ObservedObject var recorder: VoiceRecorder
    let isEnabled: Bool
    /// the composer's button column: a finger's square grown with the text
    @ScaledMetric(relativeTo: .body) private var column = SharedStyle.Size.hitTarget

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
            .font(SharedStyle.Fonts.glyph)
            .foregroundStyle(foreground)
            .symbolRenderingMode(.monochrome)
            .frame(width: column, height: ChatComposer.row(column))
            .background {
                if recorder.isRecording {
                    Circle().fill(SharedStyle.Colors.Elements.activeFill)
                }
            }
            .scaleEffect(recorder.phase == .recording(locked: false) ? 1.2 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: recorder.phase)
            .contentShape(Rectangle())
            .overlay(alignment: .bottomTrailing) {
                if recorder.phase == .recording(locked: false) {
                    handsFreeTile
                        .padding(.bottom, column + SharedStyle.Space.x12)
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
        if recorder.isRecording { return SharedStyle.Colors.Text.primaryButton }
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

    /// Over the held button: where it slides up to for the hands to be free, rising with the finger.
    private var handsFreeTile: some View {
        VStack(spacing: SharedStyle.Space.x2) {
            Image(systemName: "chevron.up")
            Text(String(localized: "Chat.voice.handsFree", defaultValue: "Hands-free"))
        }
        .font(SharedStyle.Fonts.caption.weight(.semibold))
        .foregroundStyle(SharedStyle.Colors.Text.main)
        .padding(SharedStyle.Space.x8)
        .fixedSize()
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.x12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SharedStyle.Radius.x12, style: .continuous)
                .strokeBorder(SharedStyle.Colors.Shape.separator, lineWidth: SharedStyle.Size.hairline)
        }
        .offset(y: -recorder.lift * 16)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Over the field while a note records: a red dot, the time, and how the
/// gesture goes on (anotherim-js `#recordingBar`).
struct VoiceRecordingBar: View {
    @ObservedObject var recorder: VoiceRecorder

    var body: some View {
        HStack(spacing: SharedStyle.Space.x6) {
            Circle()
                .fill(SharedStyle.Colors.Status.red)
                .frame(width: 10, height: 10)
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                Text(Self.elapsed(since: recorder.startedAt, now: context.date))
                    .font(SharedStyle.Fonts.callout)
                    .monospacedDigit()
                    .fixedSize()
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            Text(
                recorder.isLocked
                    ? String(localized: "Chat.voice.recording", defaultValue: "Recording a voice message")
                    : String(localized: "Chat.voice.gestureHint", defaultValue: "Release to send, slide up to lock, slide away to cancel")
            )
            .font(SharedStyle.Fonts.caption)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SharedStyle.Space.x12)
        .padding(.vertical, SharedStyle.Space.x8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.x16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SharedStyle.Radius.x16, style: .continuous)
                .strokeBorder(SharedStyle.Colors.Shape.separator, lineWidth: SharedStyle.Size.hairline)
        }
        .accessibilityElement(children: .combine)
    }

    /// `m:ss` since the recording began.
    static func elapsed(since start: Date?, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start ?? now)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
