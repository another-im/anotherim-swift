import SwiftfulRouting
import SwiftUI

/// A group call (GROUPCHATS-SPEC.md §3.7): who is in it and how each leg
/// stands, mute, speaker, camera, leave. The legs' media runs through the
/// same `media HostCommand`s as a 1:1 call; the audio session follows the
/// call's `groupcall Joined`/`Left` in `CallsModel`. Every leg hears our one microphone; the camera
/// goes to one leg only and video tiles are not drawn yet: the renderer registry holds one remote
/// track (a 1:1 call's).
struct GroupCallScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel

    @State private var participants: [TackyTypes.GroupcallParticipant] = []
    @State private var videoOn = false
    @State private var refreshTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: SharedStyle.Space.x16) {
            VStack(spacing: SharedStyle.Space.x4) {
                Text(room.title)
                    .font(SharedStyle.Fonts.title3.weight(.semibold))
                Text(statusLine)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                if room.state.call.joined, room.state.call.unencrypted {
                    // Something of the call went unencrypted on the user's yes
                    // (`<State>` unencrypted, libtacky 1.3.0-rc9): said for the rest of it.
                    Label(String(localized: "Rooms.call.notEncrypted", defaultValue: "Not end-to-end encrypted"), systemImage: "lock.open")
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .padding(.top, SharedStyle.Space.x16)

            List(others, id: \.nick) { participant in
                HStack {
                    Text(name(participant))
                    Spacer()
                    if participant.video {
                        Image(systemName: "video.fill").accessibilityLabel(String(localized: "Rooms.call.video", defaultValue: "Camera on"))
                    }
                    Text(legText(participant))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .listStyle(.plain)

            if let calls = env.calls {
                GroupCallControls(calls: calls, videoOn: videoOn, onVideo: toggleVideo, onLeave: leave)
            }
        }
        .padding(.bottom, SharedStyle.Space.x16)
        .background(SharedStyle.Colors.Background.light)
        .task {
            await room.start()
            await refresh()
        }
        .onDisappear {
            refreshTask?.cancel()
            room.stop()
        }
        .onChange(of: room.state.call) { _, _ in
            refreshTask?.cancel()
            refreshTask = Task {
                try? await Task.sleep(for: .milliseconds(200))
                await refresh()
            }
        }
        .onChange(of: room.toast) { _, toast in
            guard let toast else { return }
            router.showStatusToast(.normal(iconName: "phone", title: toast))
            room.toast = nil
        }
        .onChange(of: room.clearLegAsk) { _, nick in
            // libtacky 1.3.0-rc9: a participant's leg failed closed for want
            // of encryption; only a yes lets it go unencrypted.
            guard nick != nil else { return }
            router.askCallWithoutEncryption(
                onYes: { Task { await room.allowClearInCall() } },
                onNo: { room.clearLegAsk = nil }
            )
        }
    }

    private var statusLine: String {
        let call = room.state.call
        if call.joined {
            return String(localized: "Rooms.call.inCall", defaultValue: "In the call · \(max(call.count, 1)) people")
        }
        if call.active {
            return String(localized: "Rooms.call.joining", defaultValue: "Joining…")
        }
        return String(localized: "Rooms.call.ended", defaultValue: "The call has ended")
    }

    /// everyone but us, as `<State>` lists them
    private var others: [TackyTypes.GroupcallParticipant] {
        participants.filter { bare($0.jid) != room.owner.rawValue.lowercased() }
    }

    /// what they are called in the group the call belongs to; the call room's nick only when their address is hidden
    private func name(_ participant: TackyTypes.GroupcallParticipant) -> String {
        let jid = bare(participant.jid)
        return jid.isEmpty ? participant.nick : room.displayName(ofJID: jid)
    }

    private func bare(_ jid: String?) -> String {
        (jid ?? "").split(separator: "/", maxSplits: 1).first.map { $0.lowercased() } ?? ""
    }

    private func legText(_ participant: TackyTypes.GroupcallParticipant) -> String {
        if participant.preparing { return String(localized: "Rooms.call.leg.preparing", defaultValue: "Getting ready") }
        switch participant.state {
        case "active": return String(localized: "Rooms.call.leg.active", defaultValue: "Connected")
        case "connecting", "new", "proceeded": return String(localized: "Rooms.call.leg.connecting", defaultValue: "Connecting…")
        case "ended": return String(localized: "Rooms.call.leg.ended", defaultValue: "Left")

        default: return (participant.jid ?? "").isEmpty
            ? String(localized: "Rooms.call.leg.hidden", defaultValue: "Address hidden: no connection")
            : String(localized: "Rooms.call.leg.waiting", defaultValue: "Waiting")
        }
    }

    private func refresh() async {
        let callRoom = room.state.call.room
        guard !callRoom.isEmpty, let api = try? env.api() else { return }
        participants = (try? await api.groupcallParticipants(room.owner.rawValue, room: callRoom)) ?? participants
    }

    private func toggleVideo() {
        let callRoom = room.state.call.room
        guard !callRoom.isEmpty, let api = try? env.api() else { return }
        videoOn.toggle()
        let on = videoOn
        Task {
            do {
                try await api.groupcallSetVideo(room.owner.rawValue, room: callRoom, on: on)
            } catch {
                videoOn.toggle()
                router.showStatusToast(.warning(title: XMPPError.from(error).message))
            }
        }
    }

    private func leave() {
        Task {
            await room.leaveCall()
            router.dismissScreen()
        }
    }
}

private struct GroupCallControls: View {
    @ObservedObject var calls: CallsModel
    let videoOn: Bool
    let onVideo: () -> Void
    let onLeave: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Space.x16) {
            control(
                calls.isGroupCallMuted ? "mic.slash.fill" : "mic.fill",
                calls.isGroupCallMuted ? String(localized: "Rooms.call.unmute", defaultValue: "Unmute") : String(localized: "Rooms.call.mute", defaultValue: "Mute"),
                action: calls.toggleGroupCallMute
            )
            control(
                calls.isGroupCallSpeakerOn ? "speaker.wave.3.fill" : "speaker.fill",
                String(localized: "Rooms.call.speaker", defaultValue: "Speaker"),
                action: calls.toggleGroupCallSpeaker
            )
            control(
                videoOn ? "video.fill" : "video.slash.fill",
                String(localized: "Rooms.call.camera", defaultValue: "Camera"),
                action: onVideo
            )
            Button(action: onLeave) {
                Image(systemName: "phone.down.fill")
                    .font(SharedStyle.Fonts.title2)
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 60)
                    .background(SharedStyle.Colors.Status.red, in: Circle())
            }
            .accessibilityLabel(String(localized: "Rooms.call.leave", defaultValue: "Leave the call"))
        }
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(SharedStyle.Fonts.title2)
                .frame(width: 60, height: 60)
                .background(SharedStyle.Colors.Elements.inactive.opacity(0.15), in: Circle())
        }
        .accessibilityLabel(label)
    }
}

extension AnyRouter {
    /// "Call without encryption?" (libtacky 1.3.0-rc9: a Muji call never
    /// goes unencrypted without the user's yes), anotherim-js's words.
    @MainActor
    func askCallWithoutEncryption(onYes: @escaping @MainActor () -> Void, onNo: @escaping @MainActor () -> Void = {}) {
        showAlert(
            .alert,
            title: String(localized: "Rooms.call.clear.title", defaultValue: "Call without encryption?"),
            subtitle: String(localized: "Rooms.call.clear.message", defaultValue: "Someone's app cannot encrypt this call.")
        ) {
            Button(role: .cancel) {
                onNo()
            } label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                onYes()
            } label: {
                Text(String(localized: "Rooms.call.clear.confirm", defaultValue: "Call anyway"))
            }
        }
    }
}
