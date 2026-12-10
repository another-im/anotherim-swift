import SwiftfulRouting
import SwiftUI

/// A voice channel on its room's page (anotherim-js views/muc2-voice.ts):
/// the channel's row, which joins its call (or brings the call's screen back
/// while we are in it), and under it who is in the call now, from the
/// channel's occupancy the page follows (`Muc2VoiceStore.watch`): each
/// one's nick and marks -- muted, deafened, camera, a live screen, a raised
/// hand -- and, for a member who may, the moderator's menu.
///
/// Written blind on 2026-11-23 (TACKY-MIGRATION.md §10).
struct Muc2VoiceChannelRow: View {
    @ObservedObject var voice: Muc2VoiceStore
    let owner: BareJID
    let jid: String
    let title: String
    let mayModerate: Bool
    let onOpen: () -> Void
    /// The channel's own chat (libtacky 1.3.0-rc9, mux-voice-0 §12), for a
    /// channel whose #info says `chat`: its JID is a room too, joined with
    /// muc join whether or not we are in the call. Nothing joins it by itself.
    var onOpenChat: (() -> Void)?

    var body: some View {
        let info = voice.info(owner, jid)
        let unavailable = info?.transport == "none"
        Button(action: onOpen) {
            HStack {
                Image(systemName: voice.isInCall(owner, jid) ? "speaker.wave.2.fill" : "speaker.wave.2")
                    .foregroundStyle(voice.isInCall(owner, jid) ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
                Text(title)
                    .foregroundStyle(unavailable ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main)
                Spacer()
                if let count = voice.occupants(owner, jid)?.count, count > 0 {
                    Text("\(count)")
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
        }
        .disabled(unavailable)
        .accessibilityHint(voice.isInCall(owner, jid)
            ? String(localized: "Muc2.voice.open", defaultValue: "Opens the call")
            : String(localized: "Muc2.voice.join", defaultValue: "Joins the voice channel"))
        if info?.chat == true, let onOpenChat {
            Button(action: onOpenChat) {
                Label(String(localized: "Muc2.voice.chat", defaultValue: "Chat"), systemImage: "bubble.left")
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            .padding(.leading, SharedStyle.Space.x24)
            .accessibilityHint(String(localized: "Muc2.voice.chat.hint", defaultValue: "Opens the voice channel's chat"))
        }
        ForEach(voice.occupants(owner, jid) ?? []) { occupant in
            Muc2VoiceOccupantRow(occupant: occupant)
                .padding(.leading, SharedStyle.Space.x24)
                .contextMenu {
                    if mayModerate, !occupant.isSelf {
                        Muc2VoiceModerationMenu(voice: voice, owner: owner, jid: jid, occupant: occupant, stage: info?.stage ?? false)
                    }
                }
        }
    }
}

/// One participant: the nick and the marks, as the js sidebar draws them.
struct Muc2VoiceOccupantRow: View {
    let occupant: Muc2VoiceOccupant

    var body: some View {
        HStack(spacing: SharedStyle.Space.x6) {
            Text(occupant.nick.isEmpty ? occupant.occupantID : occupant.nick)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .lineLimit(1)
            Spacer(minLength: SharedStyle.Space.x4)
            Muc2VoiceMarks(occupant: occupant)
        }
    }
}

/// Mic off, deafened, camera, live, hand: one glyph each, a moderator's in red.
struct Muc2VoiceMarks: View {
    let occupant: Muc2VoiceOccupant

    var body: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if occupant.hand {
                mark("hand.raised.fill", String(localized: "Muc2.voice.mark.hand", defaultValue: "Hand raised"), moderator: false)
            }
            if occupant.screen {
                Text(String(localized: "Muc2.voice.mark.live", defaultValue: "LIVE"))
                    .font(SharedStyle.Fonts.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, SharedStyle.Space.x4)
                    .background(SharedStyle.Colors.Status.red, in: Capsule())
                    .accessibilityLabel(String(localized: "Muc2.voice.mark.screen", defaultValue: "Sharing the screen"))
            }
            if occupant.camera {
                mark("video.fill", String(localized: "Muc2.voice.mark.camera", defaultValue: "Camera on"), moderator: false)
            }
            if occupant.deafened {
                mark("speaker.slash.fill", String(localized: "Muc2.voice.mark.deafened", defaultValue: "Deafened"), moderator: occupant.serverDeaf)
            } else if occupant.muted {
                mark("mic.slash.fill", String(localized: "Muc2.voice.mark.muted", defaultValue: "Muted"), moderator: occupant.serverMute)
            }
        }
        .font(SharedStyle.Fonts.caption)
    }

    private func mark(_ icon: String, _ label: String, moderator: Bool) -> some View {
        Image(systemName: icon)
            .foregroundStyle(moderator ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.sub)
            .accessibilityLabel(label)
    }
}

/// A moderator's actions on a participant (mute-members): the microphone,
/// the camera or screen while they have one, deafening, and on a stage
/// speaker or audience. Moving and disconnecting (move-members) are left for
/// later (TODO HANDBOOK §muc2voice moderate `move`, `disconnect`).
struct Muc2VoiceModerationMenu: View {
    @ObservedObject var voice: Muc2VoiceStore
    let owner: BareJID
    let jid: String
    let occupant: Muc2VoiceOccupant
    let stage: Bool

    var body: some View {
        Button(occupant.serverMute
            ? String(localized: "Muc2.voice.mod.unmute", defaultValue: "Unmute")
            : String(localized: "Muc2.voice.mod.mute", defaultValue: "Mute"),
            systemImage: occupant.serverMute ? "mic" : "mic.slash") {
            act("server_mute", value: !occupant.serverMute)
        }
        if occupant.camera || occupant.serverMuteCamera {
            Button(occupant.serverMuteCamera
                ? String(localized: "Muc2.voice.mod.allowCamera", defaultValue: "Allow camera")
                : String(localized: "Muc2.voice.mod.stopCamera", defaultValue: "Stop camera"),
                systemImage: "video.slash") {
                act("server_mute", value: !occupant.serverMuteCamera, media: "camera")
            }
        }
        if occupant.screen || occupant.serverMuteScreen {
            Button(occupant.serverMuteScreen
                ? String(localized: "Muc2.voice.mod.allowScreen", defaultValue: "Allow screen sharing")
                : String(localized: "Muc2.voice.mod.stopScreen", defaultValue: "Stop screen sharing"),
                systemImage: "rectangle.on.rectangle.slash") {
                act("server_mute", value: !occupant.serverMuteScreen, media: "screen")
            }
        }
        Button(occupant.serverDeaf
            ? String(localized: "Muc2.voice.mod.undeafen", defaultValue: "Undeafen")
            : String(localized: "Muc2.voice.mod.deafen", defaultValue: "Deafen"),
            systemImage: occupant.serverDeaf ? "speaker.wave.2" : "speaker.slash") {
            act("server_deaf", value: !occupant.serverDeaf)
        }
        if stage {
            Button(occupant.speaker
                ? String(localized: "Muc2.voice.mod.audience", defaultValue: "Move to audience")
                : String(localized: "Muc2.voice.mod.speaker", defaultValue: "Make speaker"),
                systemImage: occupant.speaker ? "person.2" : "person.wave.2") {
                act("speaker", value: !occupant.speaker)
            }
        }
    }

    private func act(_ action: String, value: Bool, media: String? = nil) {
        Task { await voice.moderate(owner, jid, occupant: occupant, action: action, value: value, media: media) }
    }
}

// MARK: - The call

/// A voice channel's call (the group-call screen's shape, `GroupCallScreen`):
/// who is in it with their marks, Watch on a member who shares a screen,
/// and our controls -- mute, deafen, speaker, camera, a raised hand on a
/// stage, leave. The audio session follows the call's groupcall
/// `Joined`/`Left` in `CallsModel`, as any group call's. A watched screen
/// is said and its stream named; drawing it waits for the video tiles the
/// group-call screen has not got yet (TODO HANDBOOK §groupcall
/// watch_stream, `<StreamWatch>`: VideoRendererRegistry holds one remote
/// track, a 1:1 call's).
struct Muc2VoiceCallScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var voice: Muc2VoiceStore
    let owner: BareJID
    let channel: String
    let title: String

    init(env: AppEnvironment, owner: BareJID, channel: String, title: String) {
        _voice = ObservedObject(wrappedValue: env.muc2Voice)
        self.owner = owner
        self.channel = RoomAddress.room(channel)
        self.title = title
    }

    private var own: Muc2VoiceStore.OwnCall? {
        guard let call = voice.ownCall, call.owner == owner, call.channel == channel else { return nil }
        return call
    }

    var body: some View {
        VStack(spacing: SharedStyle.Space.x16) {
            VStack(spacing: SharedStyle.Space.x4) {
                Text(title)
                    .font(SharedStyle.Fonts.title3.weight(.semibold))
                Text(statusLine)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                if own?.e2ee == "none" {
                    // The SFU's operator hears everything: said, as the schema asks.
                    Label(String(localized: "Muc2.voice.notEncrypted", defaultValue: "Not end-to-end encrypted"), systemImage: "lock.open")
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .padding(.top, SharedStyle.Space.x16)

            List(voice.occupants(owner, channel) ?? []) { occupant in
                HStack {
                    Muc2VoiceOccupantRow(occupant: occupant)
                    if occupant.screen, !occupant.isSelf {
                        Button(occupant.watching
                            ? String(localized: "Muc2.voice.unwatch", defaultValue: "Stop watching")
                            : String(localized: "Muc2.voice.watch", defaultValue: "Watch")) {
                            Task { await voice.setWatching(owner, channel, occupant: occupant, !occupant.watching) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .listStyle(.plain)

            controls
        }
        .padding(.bottom, SharedStyle.Space.x16)
        .background(SharedStyle.Colors.Background.light)
        .onChange(of: voice.notice) { _, notice in
            guard let notice else { return }
            router.showStatusToast(.warning(title: notice))
            voice.notice = nil
        }
        .onChange(of: own == nil) { _, gone in
            // Out of the call (our leave, a move, the room gone): the screen goes.
            if gone { router.dismissScreen() }
        }
    }

    private var statusLine: String {
        guard let own else { return String(localized: "Muc2.voice.ended", defaultValue: "Not in the call") }
        if own.phase == "joining" { return String(localized: "Muc2.voice.joining", defaultValue: "Joining…") }
        let count = max(voice.occupants(owner, channel)?.count ?? 1, 1)
        return String(localized: "Muc2.voice.inCall", defaultValue: "In the call · \(count) people")
    }

    @ViewBuilder private var controls: some View {
        let muted = own?.muted ?? false
        let deafened = own?.deafened ?? false
        let camera = own?.camera ?? false
        let hand = own?.hand ?? false
        let muteLabel = muted ? String(localized: "Rooms.call.unmute", defaultValue: "Unmute") : String(localized: "Rooms.call.mute", defaultValue: "Mute")
        let deafLabel = deafened
            ? String(localized: "Muc2.voice.undeafen", defaultValue: "Undeafen")
            : String(localized: "Muc2.voice.deafen", defaultValue: "Deafen")
        let handLabel = hand
            ? String(localized: "Muc2.voice.lowerHand", defaultValue: "Lower hand")
            : String(localized: "Muc2.voice.raiseHand", defaultValue: "Raise hand")
        HStack(spacing: SharedStyle.Space.x12) {
            control(muted ? "mic.slash.fill" : "mic.fill", muteLabel) {
                // The app's own microphone (CallsModel) and the others' view of it.
                if let calls = env.calls, calls.isInGroupCall, calls.isGroupCallMuted == muted { calls.toggleGroupCallMute() }
                Task { await voice.setMuted(owner, channel, !muted) }
            }
            control(deafened ? "speaker.slash.fill" : "headphones", deafLabel) {
                Task { await voice.setDeafened(owner, channel, !deafened) }
            }
            if let calls = env.calls {
                Muc2SpeakerControl(calls: calls)
            }
            if voice.info(owner, channel)?.video != false {
                control(camera ? "video.fill" : "video.slash.fill", String(localized: "Rooms.call.camera", defaultValue: "Camera")) {
                    Task { await voice.setCamera(owner, channel, !camera) }
                }
            }
            if voice.info(owner, channel)?.stage == true {
                control(hand ? "hand.raised.fill" : "hand.raised", handLabel) {
                    Task { await voice.setHand(owner, channel, raised: !hand) }
                }
            }
            Button {
                Task {
                    await voice.leave(owner, channel)
                    router.dismissScreen()
                }
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(SharedStyle.Fonts.title2)
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(SharedStyle.Colors.Status.red, in: Circle())
            }
            .accessibilityLabel(String(localized: "Rooms.call.leave", defaultValue: "Leave the call"))
        }
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(SharedStyle.Fonts.title2)
                .frame(width: 56, height: 56)
                .background(SharedStyle.Colors.Elements.inactive.opacity(0.15), in: Circle())
        }
        .accessibilityLabel(label)
    }
}

/// The loudspeaker, the group call's own switch (`CallsModel`).
private struct Muc2SpeakerControl: View {
    @ObservedObject var calls: CallsModel

    var body: some View {
        Button(action: calls.toggleGroupCallSpeaker) {
            Image(systemName: calls.isGroupCallSpeakerOn ? "speaker.wave.3.fill" : "speaker.fill")
                .font(SharedStyle.Fonts.title2)
                .frame(width: 56, height: 56)
                .background(SharedStyle.Colors.Elements.inactive.opacity(0.15), in: Circle())
        }
        .accessibilityLabel(String(localized: "Rooms.call.speaker", defaultValue: "Speaker"))
    }
}
