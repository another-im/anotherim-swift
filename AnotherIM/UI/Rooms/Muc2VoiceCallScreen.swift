import SwiftfulRouting
import SwiftUI

/// A voice channel's call: who is in it with their marks, Watch on a shared screen, the channel's chat, and our
/// controls: microphone, deafen, speaker, camera, a raised hand on a stage, leave. Folded by the chevron, the
/// call goes on and the channel's row on the room page brings the screen back. The audio session follows the
/// call's groupcall `Joined`/`Left` in `CallsModel`; a watched screen is said and its stream named, not drawn.
struct Muc2VoiceCallScreen: View {
    @Environment(\.router) private var router
    @ObservedObject private var voice: Muc2VoiceStore
    private let calls: CallsModel?
    let owner: BareJID
    let channel: String
    let title: String
    var onOpenChat: (() -> Void)?

    init(env: AppEnvironment, owner: BareJID, channel: String, title: String, onOpenChat: (() -> Void)? = nil) {
        _voice = ObservedObject(wrappedValue: env.muc2Voice)
        calls = env.calls
        self.owner = owner
        self.channel = RoomAddress.room(channel)
        self.title = title
        self.onOpenChat = onOpenChat
    }

    private var own: Muc2VoiceStore.OwnCall? {
        guard let call = voice.ownCall, call.owner == owner, call.channel == channel else { return nil }
        return call
    }

    private var info: TackyTypes.MuxVoiceInfo? { voice.info(owner, channel) }

    var body: some View {
        Group {
            // the speaker's state is the calls model's, heard here so its button redraws
            if let calls {
                Muc2CallsSpeaker(calls: calls) { face(isSpeakerOn: $0) }
            } else {
                face(isSpeakerOn: nil)
            }
        }
        .onChange(of: voice.notice) { _, notice in
            guard let notice else { return }
            router.showStatusToast(.warning(title: notice))
            voice.notice = nil
        }
        .onChange(of: own == nil) { _, gone in
            // out of the call (our leave, a move, the room gone): the screen goes
            if gone { router.dismissScreen() }
        }
    }

    private func face(isSpeakerOn: Bool?) -> some View {
        Muc2VoiceCallFace(
            title: title,
            status: statusLine,
            isEncrypted: own?.e2ee != "none",
            occupants: voice.occupants(owner, channel) ?? [],
            own: own,
            offersChat: info?.chat == true && onOpenChat != nil,
            offersCamera: info?.video != false,
            isStage: info?.stage == true,
            isSpeakerOn: isSpeakerOn,
            act: act
        )
    }

    private var statusLine: String {
        guard let own else { return String(localized: "Muc2.voice.ended", defaultValue: "Not in the call") }
        if own.phase == "joining" { return String(localized: "Muc2.voice.joining", defaultValue: "Joining…") }
        let count = max(voice.occupants(owner, channel)?.count ?? 1, 1)
        return String(localized: "Muc2.voice.inCall", defaultValue: "In the call · \(count) people")
    }

    private func act(_ action: Muc2VoiceCallFace.Action) {
        switch action {
        case .fold:
            router.dismissScreen()

        case .chat:
            router.dismissScreen()
            onOpenChat?()

        case .mute:
            let muted = own?.muted ?? false
            // the app's own microphone and the others' view of it
            if let calls, calls.isInGroupCall, calls.isGroupCallMuted == muted { calls.toggleGroupCallMute() }
            Task { await voice.setMuted(owner, channel, !muted) }

        case .deafen:
            Task { await voice.setDeafened(owner, channel, !(own?.deafened ?? false)) }

        case .speaker:
            calls?.toggleGroupCallSpeaker()

        case .camera:
            Task { await voice.setCamera(owner, channel, !(own?.camera ?? false)) }

        case .hand:
            Task { await voice.setHand(owner, channel, raised: !(own?.hand ?? false)) }

        case .watch(let occupant):
            Task { await voice.setWatching(owner, channel, occupant: occupant, !occupant.watching) }

        case .leave:
            Task {
                await voice.leave(owner, channel)
                router.dismissScreen()
            }
        }
    }
}

/// The call's face, drawn from plain values.
struct Muc2VoiceCallFace: View {
    enum Action {
        case fold, chat, mute, deafen, speaker, camera, hand, leave
        case watch(Muc2VoiceOccupant)
    }

    let title: String
    let status: String
    let isEncrypted: Bool
    let occupants: [Muc2VoiceOccupant]
    let own: Muc2VoiceStore.OwnCall?
    let offersChat: Bool
    let offersCamera: Bool
    let isStage: Bool
    /// nil where the app has no call audio to switch
    let isSpeakerOn: Bool?
    let act: (Action) -> Void

    var body: some View {
        List {
            if !isEncrypted {
                Section {
                    Label(String(localized: "Muc2.voice.notEncrypted", defaultValue: "Not end-to-end encrypted"), systemImage: "lock.open")
                        .font(SharedStyle.Fonts.footnote)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            Section {
                ForEach(occupants) { occupant in
                    HStack(spacing: SharedStyle.Space.x8) {
                        Muc2VoiceOccupantRow(occupant: occupant)
                        if occupant.screen, !occupant.isSelf {
                            Button(occupant.watching
                                ? String(localized: "Muc2.voice.unwatch", defaultValue: "Stop watching")
                                : String(localized: "Muc2.voice.watch", defaultValue: "Watch")) { act(.watch(occupant)) }
                                .buttonStyle(.kitChipSecondary)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        .kitBar(
            title, subtitle: status,
            leading: {
                KitBarButton(systemImage: "chevron.down", label: String(localized: "Muc2.voice.fold", defaultValue: "Hide the call")) { act(.fold) }
            },
            trailing: {
                if offersChat {
                    KitBarButton(systemImage: "bubble.left", label: String(localized: "Muc2.voice.chat", defaultValue: "Chat")) { act(.chat) }
                        .accessibilityHint(String(localized: "Muc2.voice.chat.hint", defaultValue: "Opens the voice channel's chat"))
                }
            }
        )
    }

    private var controls: some View {
        let muted = own?.muted ?? false
        let deafened = own?.deafened ?? false
        let camera = own?.camera ?? false
        let hand = own?.hand ?? false
        return VStack(spacing: SharedStyle.Space.x8) {
            HStack(spacing: SharedStyle.Space.x8) {
                KitActionButton(
                    systemImage: muted ? "mic.slash.fill" : "mic.fill",
                    title: muted ? String(localized: "Rooms.call.unmute", defaultValue: "Unmute") : String(localized: "Rooms.call.mute", defaultValue: "Mute")
                ) { act(.mute) }
                KitActionButton(
                    systemImage: deafened ? "speaker.slash.fill" : "headphones",
                    title: deafened ? String(localized: "Muc2.voice.undeafen", defaultValue: "Undeafen") : String(localized: "Muc2.voice.deafen", defaultValue: "Deafen")
                ) { act(.deafen) }
                if let isSpeakerOn {
                    KitActionButton(
                        systemImage: isSpeakerOn ? "speaker.wave.3.fill" : "speaker.fill",
                        title: String(localized: "Rooms.call.speaker", defaultValue: "Speaker")
                    ) { act(.speaker) }
                }
                if offersCamera {
                    KitActionButton(
                        systemImage: camera ? "video.fill" : "video.slash.fill",
                        title: String(localized: "Rooms.call.camera", defaultValue: "Camera")
                    ) { act(.camera) }
                }
                if isStage {
                    KitActionButton(
                        systemImage: hand ? "hand.raised.fill" : "hand.raised",
                        title: hand ? String(localized: "Muc2.voice.lowerHand", defaultValue: "Lower hand") : String(localized: "Muc2.voice.raiseHand", defaultValue: "Raise hand")
                    ) { act(.hand) }
                }
            }
            Button(String(localized: "Rooms.call.leave", defaultValue: "Leave the call")) { act(.leave) }
                .buttonStyle(.kitDestructive)
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Space.x8)
        .background(Color(.systemGroupedBackground))
    }
}

private struct Muc2CallsSpeaker<Content: View>: View {
    @ObservedObject var calls: CallsModel
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        content(calls.isGroupCallSpeakerOn)
    }
}
