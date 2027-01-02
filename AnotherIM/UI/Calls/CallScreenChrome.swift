import SwiftUI

/// How the call's chrome is painted. On the peer's colour it follows the theme; over video it is fixed: white words
/// and glyphs, every round button on the same dark wash, white with a dark glyph while on, whatever the theme.
struct CallLook {
    let onVideo: Bool
    /// the peer's colour under the voice look, for a glyph cut out of a button that is on
    let ground: Color

    var ink: Color {
        onVideo ? SharedStyle.Colors.OverMedia.ink : SharedStyle.Colors.Text.main
    }

    var secondary: Color {
        ink.opacity(onVideo ? 1 : 0.68)
    }

    var caption: Color {
        ink.opacity(onVideo ? 1 : 0.8)
    }

    /// a round button at rest, and the emoji's capsule
    var wash: Color {
        onVideo ? SharedStyle.Colors.OverMedia.wash : SharedStyle.Colors.Text.main.opacity(0.1)
    }

    var onFill: Color {
        onVideo ? SharedStyle.Colors.OverMedia.ink : SharedStyle.Colors.Text.main
    }

    /// a white disc's edge over video, where the picture may be as white
    var onRing: Color {
        onVideo ? SharedStyle.Colors.OverMedia.shade.opacity(0.3) : .clear
    }

    var onInk: Color {
        onVideo ? SharedStyle.Colors.OverMedia.shade : ground
    }
}

/// The shade from the top of the screen behind the strip over video: dark enough right behind the words for white
/// small text on a white picture, then eased out to clear over a short way; nothing on a black picture. Still: drawn
/// once for its size, shown and hidden with the chrome.
struct CallScreenShade: View {
    /// the strip's extent from the top
    let solid: CGFloat

    var body: some View {
        LinearGradient(
            stops: CallScreenLayout.shadeStops(solid: solid, fade: CallMetrics.shadeFade, strength: CallMetrics.shade),
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: solid + CallMetrics.shadeFade)
        .frame(maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The top of the call's screen. On the peer's colour the button that folds the call alone; over video one small
/// strip: that button, who and how long on one line, the address of a peer with a name, their note and the warning
/// under it, and the security emoji at its end. Where the line has no room the emoji go under it, then the time and the
/// notes too; only where the name alone does not fit it gives up its middle. Its type grows no further than a bar's
/// (`CallScreenLayout.stripTypeCap`).
struct CallScreenHeader: View {
    let call: CallSnapshot
    let look: CallLook
    let fold: (@MainActor () -> Void)?
    let expandSecurity: () -> Void

    var body: some View {
        if look.onVideo {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: SharedStyle.Space.x8) {
                    foldButton
                    title
                    Spacer(minLength: SharedStyle.Space.x8)
                    security
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: SharedStyle.Space.x8) {
                        foldButton
                        title
                        Spacer(minLength: 0)
                    }
                    security
                        .padding(.leading, SharedStyle.Size.hitTarget + SharedStyle.Space.x8)
                }
                stacked(nameFits: true)
                stacked(nameFits: false)
            }
            .foregroundStyle(look.ink)
            .dynamicTypeSize(...CallScreenLayout.stripTypeCap)
        } else {
            HStack {
                foldButton
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var foldButton: some View {
        if let fold {
            Button(action: fold) {
                KitBarGlyph(systemImage: "chevron.down", tint: look.ink)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Muc2.voice.fold", defaultValue: "Hide the call"))
        }
    }

    /// who and how long on one line, the notes under it; the name whole, or the line does not fit
    private var title: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: SharedStyle.Space.x6) {
                name(fits: true)
                status
            }
            address
            notes
        }
        .accessibilityElement(children: .combine)
    }

    /// the name alone beside the button, the time, the notes and the emoji under it
    private func stacked(nameFits: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: SharedStyle.Space.x8) {
                foldButton
                name(fits: nameFits)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                VStack(alignment: .leading, spacing: 0) {
                    address
                    status
                    notes
                }
                .accessibilityElement(children: .combine)
                security
            }
            .padding(.leading, SharedStyle.Size.hitTarget + SharedStyle.Space.x8)
        }
    }

    @ViewBuilder
    private func name(fits: Bool) -> some View {
        let name = Text(call.name)
            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
            .lineLimit(1)
        if fits {
            name.fixedSize()
        } else {
            name.truncationMode(.middle)
        }
    }

    private var status: some View {
        CallStatusLabel(call: call)
            .font(SharedStyle.Fonts.subheadline.monospacedDigit())
            .lineLimit(1)
            .fixedSize()
    }

    /// gives up its middle and never moves the line over it
    @ViewBuilder
    private var address: some View {
        if let address = call.address {
            Text(address)
                .font(SharedStyle.Fonts.footnote)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
    }

    private var notes: some View {
        ForEach([call.peerNote, call.warning.isEmpty ? nil : call.warning].compactMap(\.self), id: \.self) { line in
            Text(line)
                .font(SharedStyle.Fonts.footnote)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var security: some View {
        if call.security.shows {
            CallSecurityKey(security: call.security, ink: look.ink, wash: look.wash, emojiFont: SharedStyle.Fonts.caption, spacing: SharedStyle.Space.x2, expand: expandSecurity)
        }
    }
}

/// Under the name: the phase or the time, the peer's note, the warning, the failure's reason once over, and the
/// security row.
struct CallScreenFacts: View {
    let call: CallSnapshot
    let look: CallLook
    let expandSecurity: () -> Void

    var body: some View {
        CallStatusLabel(call: call)
            .font(SharedStyle.Fonts.subheadline.monospacedDigit())
            .foregroundStyle(look.secondary)
            .lineLimit(2)
            .multilineTextAlignment(.center)
        if call.isLive, let note = call.peerNote {
            line(note)
        }
        if call.isLive, !call.warning.isEmpty {
            line(call.warning)
        }
        if let end = call.end, end.failed, !end.reason.isEmpty {
            line(end.reason)
        }
        if call.isLive, call.security.shows {
            CallSecurityKey(security: call.security, ink: look.ink, wash: look.wash, expand: expandSecurity)
                .padding(.top, SharedStyle.Space.x4)
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(SharedStyle.Fonts.footnote)
            .foregroundStyle(look.secondary)
            .multilineTextAlignment(.center)
            .lineLimit(3)
    }
}

/// The round buttons with their words: Speaker, Mute, Camera, Flip and End in a call; Decline and Answer while it
/// rings on the Mac; Retry and Close once over. Over video one row of smaller buttons, End in it, with no words (they
/// still say them to VoiceOver), so the picture keeps the screen.
struct CallScreenButtons: View {
    let call: CallSnapshot
    let look: CallLook
    let accent: SharedStyle.Avatar.Style
    let actions: CallActions
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        switch call.phase {
        case .ended:
            HStack(alignment: .top, spacing: SharedStyle.Space.x48) {
                if call.offersRetry {
                    button("arrow.clockwise", .callActionRetry, side: CallMetrics.primary, fill: look.onFill, ink: look.onInk, action: actions.retry)
                }
                button("xmark", .callActionClose, side: CallMetrics.primary, fill: look.wash, ink: look.ink, action: actions.close)
            }

        case .ringingIn:
            VStack(spacing: SharedStyle.Space.x24) {
                secondary
                HStack(alignment: .top, spacing: SharedStyle.Space.x48) {
                    button("xmark", .callActionDecline, side: CallMetrics.primary, fill: SharedStyle.Colors.Status.red, ink: SharedStyle.Colors.OverMedia.ink, action: actions.decline)
                    button("checkmark", .callActionAnswer, side: CallMetrics.primary, fill: accent.ink, ink: accent.fill, action: actions.accept)
                }
            }

        default:
            if look.onVideo {
                ViewThatFits(in: .horizontal) {
                    ForEach([SharedStyle.Space.x24, SharedStyle.Space.x16, SharedStyle.Space.x8], id: \.self) { spacing in
                        HStack(alignment: .top, spacing: spacing) {
                            secondaryButtons
                            end
                        }
                    }
                }
            } else {
                VStack(spacing: SharedStyle.Space.x24) {
                    secondary
                    end
                }
            }
        }
    }

    private var side: CGFloat {
        look.onVideo ? CallMetrics.compactControl : CallMetrics.control
    }

    private var showsTitles: Bool {
        !look.onVideo && CallScreenLayout.showsCaptions(typeSize)
    }

    private var end: some View {
        button(
            "phone.down.fill", .callActionEnd, side: look.onVideo ? CallMetrics.compactControl : CallMetrics.primary,
            fill: SharedStyle.Colors.Status.red, ink: SharedStyle.Colors.OverMedia.ink, action: actions.hangUp
        )
    }

    /// four buttons a side apart are wider than a 320 point screen: there they close up
    private var secondary: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: SharedStyle.Space.x24) {
                secondaryButtons
            }
            HStack(alignment: .top, spacing: SharedStyle.Space.x8) {
                secondaryButtons
            }
        }
    }

    @ViewBuilder
    private var secondaryButtons: some View {
        toggle(speakerGlyph, .callActionSpeaker, isOn: call.route == .speaker, action: actions.toggleSpeaker)
        toggle(call.isMuted ? "mic.slash.fill" : "mic.fill", .callActionMute, isOn: call.isMuted, action: actions.toggleMute)
        if CallRules.showsCameraButton(call) {
            camera
        }
        if CallRules.showsFlipButton(call) {
            toggle("camera.rotate.fill", .callActionFlip, isOn: false, action: actions.flipCamera)
        }
    }

    /// a headset takes the sound: the button says so and still moves it to the speaker
    private var speakerGlyph: String {
        switch call.route {
        case .receiver: "speaker.wave.2.fill"
        case .speaker: "speaker.wave.3.fill"
        case .headset: "headphones"
        }
    }

    /// on while it sends; waiting for the camera a spinner on the button, which still takes a tap; dimmed on a call
    /// that never takes video
    @ViewBuilder
    private var camera: some View {
        if call.camera == .pending {
            Button(action: actions.toggleCamera) {
                VStack(spacing: SharedStyle.Space.x6) {
                    ProgressView()
                        .tint(look.ink)
                        .frame(width: side, height: side)
                        .background(look.wash, in: Circle())
                    if showsTitles {
                        Text(String(localized: .callActionCamera))
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(look.caption)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: .callActionCamera))
            .accessibilityValue(String(localized: "Call.camera.pending", defaultValue: "Turning on"))
        } else if CallRules.cameraBlocked(call) {
            // drawn unusable, the tap says why (anotherim-js call-view.ts)
            toggle("video.slash.fill", .callActionCamera, isOn: false, action: actions.toggleCamera)
                .opacity(0.4)
                .accessibilityValue(call.noVideoThrough.map { CallCameraRefusal.gateway($0).notice(name: call.name) } ?? "")
        } else {
            toggle(call.camera == .on ? "video.fill" : "video.slash.fill", .callActionCamera, isOn: call.camera == .on, action: actions.toggleCamera)
        }
    }

    private func toggle(_ glyph: String, _ title: LocalizedStringResource, isOn: Bool, action: @escaping @MainActor () -> Void) -> some View {
        button(glyph, title, fill: isOn ? look.onFill : look.wash, ink: isOn ? look.onInk : look.ink, ring: isOn ? look.onRing : .clear, isSelected: isOn, action: action)
    }

    private func button(
        _ glyph: String,
        _ title: LocalizedStringResource,
        side: CGFloat? = nil,
        fill: Color,
        ink: Color,
        ring: Color = .clear,
        isSelected: Bool = false,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        CallRoundButton(
            systemImage: glyph,
            title: String(localized: title),
            side: side ?? self.side,
            fill: fill,
            ink: ink,
            ring: ring,
            caption: look.caption,
            isSelected: isSelected,
            showsTitle: showsTitles,
            action: action
        )
    }
}
