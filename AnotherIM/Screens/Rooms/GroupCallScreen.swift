import SwiftfulRouting
import SwiftUI

/// A group call (GROUPCHATS-SPEC.md §3.7): who is in it and how each leg
/// stands, mute, speaker, camera, leave. The legs' media runs through the
/// same `media HostCommand`s as a 1:1 call; the audio session follows the
/// call's `groupcall Joined`/`Left` in `CallsModel`. Video tiles are not drawn yet: the renderer
/// registry holds one remote track (a 1:1 call's).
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
            }
            .padding(.top, SharedStyle.Space.x16)

            List(participants, id: \.nick) { participant in
                HStack {
                    Text(participant.nick)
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
        // a participant's leg refused for want of encryption mid-call: dialled again unencrypted only on a yes
        .alert(GroupCallClear.askTitle, isPresented: Binding(get: { room.clearLegAsk != nil }, set: { if !$0 { room.clearLegAsk = nil } })) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(GroupCallClear.askConfirm) {
                Task { await room.allowClearInCall() }
            }
        } message: {
            Text(GroupCallClear.askMessage)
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
