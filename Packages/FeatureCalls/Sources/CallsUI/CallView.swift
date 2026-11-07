import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import CallsCore
import SwiftUI

/// The call screen: the one-to-one call, or the group call when there is
/// none. Always dark, as a call is. The app draws the video (`video`); a
/// room's name comes from the shell (`groupTitle`).
public struct CallView: View {
    let model: CallModel
    let video: (CallVideo) -> AnyView
    let groupTitle: (ChatID) -> String

    public init(
        model: CallModel, video: @escaping (CallVideo) -> AnyView = { _ in AnyView(Color.black) },
        groupTitle: @escaping (ChatID) -> String = { $0.jid }
    ) {
        (self.model, self.video, self.groupTitle) = (model, video, groupTitle)
    }

    public var body: some View {
        Group {
            if let call = model.state.call {
                OneToOneCallView(call: call, model: model, video: video)
                    .id(call.id)
            } else if let group = model.state.group {
                GroupCallView(group: group, title: groupTitle(group.chat), model: model)
            } else {
                Color.black.ignoresSafeArea()
            }
        }
        .environment(\.colorScheme, .dark)
        .alert(Text("Not done", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
        // Over the call screen while it is up: the app under it cannot show an alert then.
        .modifier(NoticeAlert(model: model, shown: model.isPresented))
    }
}

/// A refused call until it is dismissed, titled by what was refused.
private struct NoticeAlert: ViewModifier {
    let model: CallModel
    let shown: Bool

    func body(content: Content) -> some View {
        let notice = model.state.notice
        content.alert(title(notice), isPresented: Binding(get: { shown && notice != nil }, set: { if !$0 { model.send(.dismissNotice) } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: notice?.text ?? "")
        }
    }

    private func title(_ notice: CallNotice?) -> Text {
        switch notice?.kind {
        case .notAnswered: Text("Call not answered", bundle: .module)
        case .notPlaced, nil: Text("Call not placed", bundle: .module)
        }
    }
}

public extension View {
    /// The call over the app: full screen on iOS, a sheet on the Mac; when
    /// folded, a bar on top that unfolds it; a refused call as an alert.
    func callScreen(_ model: CallModel, video: @escaping (CallVideo) -> AnyView, groupTitle: @escaping (ChatID) -> String) -> some View {
        let shown = Binding(get: { model.isPresented }, set: { if !$0 { model.isMinimized = true } })
        let screen = CallView(model: model, video: video, groupTitle: groupTitle)
        // Above the app, not an inset of it: an inset left the navigation bar's buttons under the bar.
        return VStack(spacing: 0) {
            CallBar(model: model, groupTitle: groupTitle)
            self
        }
            #if os(iOS)
            .fullScreenCover(isPresented: shown) { screen }
            #else
            .sheet(isPresented: shown) { screen.frame(minWidth: 420, idealWidth: 480, minHeight: 620, idealHeight: 720) }
            #endif
            .modifier(NoticeAlert(model: model, shown: !model.isPresented))
            .task { await model.follow() }
    }
}

/// A folded call: who, and the time or how it stands; a tap unfolds it.
public struct CallBar: View {
    let model: CallModel
    let groupTitle: (ChatID) -> String

    public init(model: CallModel, groupTitle: @escaping (ChatID) -> String = { $0.jid }) {
        (self.model, self.groupTitle) = (model, groupTitle)
    }

    public var body: some View {
        if model.isActive, model.isMinimized {
            Button { model.isMinimized = false } label: {
                HStack(spacing: Space.small) {
                    Image(systemName: model.state.call?.video == true ? "video.fill" : "phone.fill")
                    name.fontWeight(.semibold).lineLimit(1)
                    Spacer(minLength: Space.small)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        status(at: context.date).monospacedDigit()
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.white)
                .padding(.horizontal, Space.regular)
                .padding(.vertical, Space.small)
                .frame(maxWidth: .infinity)
                .background(.positiveFill)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Returns to the call", bundle: .module))
            .accessibilityIdentifier("call.bar")
        }
    }

    private var name: Text {
        if let call = model.state.call { return Text(verbatim: call.name) }
        return Text(verbatim: model.state.group.map { groupTitle($0.chat) } ?? "")
    }

    private func status(at now: Date) -> Text {
        if let call = model.state.call { return CallWords.status(CallModel.status(of: call), now: now) }
        return CallWords.people(model.state.group?.participants.count ?? 0)
    }
}

// MARK: - One to one

private struct OneToOneCallView: View {
    let call: OngoingCall
    let model: CallModel
    let video: (CallVideo) -> AnyView
    /// Our own video fills the screen, the peer's is the tile.
    @State private var swapped = false
    @State private var controlsHidden = false
    @State private var corner = Alignment.bottomTrailing
    @State private var drag = CGSize.zero
    /// Where the bars end, in the screen's space: the tile stays between them.
    @State private var topBarBottom: CGFloat = 0
    @State private var identityBottom: CGFloat = 0
    @State private var controlsTop: CGFloat = 0
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated private static let space = "call"

    private var remoteReady: Bool { call.video && call.remoteVideo && call.phase == .connected }
    private var localReady: Bool { call.video && call.localVideo && call.cameraOn }
    /// What fills the screen is video, not the avatar.
    private var videoFills: Bool { swapped ? localReady : remoteReady }
    private var showsTile: Bool { swapped ? remoteReady : localReady }
    /// A tap over the video hides the controls; never under VoiceOver, which would lose End.
    private var hidesControls: Bool { controlsHidden && videoFills && !voiceOver && !call.isOver }

    var body: some View {
        ZStack {
            if videoFills {
                video(swapped ? .local : .remote).ignoresSafeArea()
            } else {
                CallBackdrop(avatar: avatar)
            }
            if showsTile, !call.isOver {
                tile
            }
            VStack(spacing: Space.large) {
                if !hidesControls {
                    topBar.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).maxY } action: { topBarBottom = $0 }
                }
                if videoFills {
                    compactIdentity.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).maxY } action: { identityBottom = $0 }
                } else {
                    Spacer()
                    identity
                }
                Spacer()
                if !hidesControls {
                    controls
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: { controlsTop = $0 }
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(Space.regular)
        }
        .coordinateSpace(.named(Self.space))
        .foregroundStyle(.white)
        .contentShape(.rect)
        .onTapGesture {
            guard videoFills, !call.isOver, !voiceOver else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { controlsHidden.toggle() }
        }
    }

    private var avatar: Avatar {
        Avatar(name: call.name, jid: call.peer.jid, account: call.peer.account)
    }

    private var topBar: some View {
        HStack {
            MinimizeButton(model: model)
            Spacer()
            #if os(iOS)
            // Here rather than in the row below, which a fifth button made wider than a phone.
            if call.video, call.cameraOn, !call.isOver, !call.isRinging {
                Button { model.send(.switchCamera) } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .anotherGlass(in: .circle, interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Flip", bundle: .module))
                .accessibilityIdentifier("call.flip")
            }
            #endif
        }
    }

    private var identity: some View {
        VStack(spacing: Space.medium) {
            AvatarView(avatar, size: AvatarSize.profile * 1.3)
            Text(verbatim: call.name)
                .accessibilityIdentifier("call.name")
                .font(.title.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
            statusLine
            if !call.warning.isEmpty, !call.isOver {
                Text(verbatim: call.warning).font(.footnote).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
            }
            CallSecurity(call: call)
        }
    }

    private var compactIdentity: some View {
        VStack(spacing: Space.tight) {
            Text(verbatim: call.name).font(.title3.weight(.semibold)).lineLimit(1)
            statusLine
            CallSecurity(call: call)
        }
        .shadow(color: .black.opacity(0.5), radius: 6)
    }

    private var statusLine: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            CallWords.status(CallModel.status(of: call), now: context.date)
                .font(.headline.monospacedDigit())
                .foregroundStyle(.white.opacity(0.75))
        }
        .accessibilityIdentifier("call.status")
    }

    /// The other video, small; drag it to any corner, tap it to swap. It
    /// keeps clear of the name above and the controls below, wherever their
    /// text size puts them.
    private var tile: some View {
        GeometryReader { space in
            let top = (videoFills ? identityBottom : hidesControls ? 0 : topBarBottom) + Space.small
            let bottom = hidesControls ? Space.regular : max(Space.regular, space.size.height - controlsTop + Space.small)
            video(swapped ? .remote : .local)
                .frame(width: 112, height: 164)
                .clipShape(.rect(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.2)) }
                .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
                .offset(drag)
                .gesture(
                    DragGesture(coordinateSpace: .named(Self.space))
                        .onChanged { drag = $0.translation }
                        .onEnded { value in
                            let end = value.predictedEndLocation
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                corner = Alignment(
                                    horizontal: end.x < space.size.width / 2 ? .leading : .trailing,
                                    vertical: end.y < space.size.height / 2 ? .top : .bottom
                                )
                                drag = .zero
                            }
                        }
                )
                .onTapGesture { withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) { swapped.toggle() } }
                .accessibilityLabel(Text("Swap videos", bundle: .module))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { swapped.toggle() }
                .accessibilityIdentifier("call.tile")
                .padding(.horizontal, Space.regular)
                .padding(.top, top)
                .padding(.bottom, bottom)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner)
        }
    }

    @ViewBuilder
    private var controls: some View {
        if call.isOver {
            // How it ended is the status line's.
            VStack(spacing: Space.large) {
                if call.phase == .failed, !call.reason.isEmpty {
                    Text(verbatim: call.reason).font(.footnote).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                }
                AnotherGlassGroup {
                    HStack(alignment: .top, spacing: Space.large * 2) {
                        if CallModel.canCallAgain(call) {
                            ActionButton(Text("Call Again", bundle: .module), systemImage: "arrow.clockwise", style: .circle) { model.send(.callAgain) }
                                .accessibilityIdentifier("call.callAgain")
                        }
                        ActionButton(Text("Close", bundle: .module), systemImage: "xmark", style: .circle) { model.send(.close) }
                            .accessibilityIdentifier("call.close")
                    }
                }
            }
        } else if call.isRinging {
            VStack(spacing: Space.large) {
                AnotherGlassGroup {
                    HStack(alignment: .top, spacing: Space.large * 2) {
                        CallControls.mute(call.muted, model: model)
                        #if os(iOS)
                        CallControls.speaker(call.speaker, model: model)
                        #endif
                    }
                }
                HStack(alignment: .top, spacing: Space.large * 3) {
                    ActionButton(Text("Decline", bundle: .module), systemImage: "phone.down.fill", role: .destructive, style: .circle) { model.send(.decline) }
                        .accessibilityIdentifier("call.decline")
                    AcceptButton(video: call.video) { model.send(.accept) }
                }
            }
        } else {
            AnotherGlassGroup {
                HStack(alignment: .top, spacing: Space.medium) {
                    CallControls.mute(call.muted, model: model)
                    #if os(iOS)
                    CallControls.speaker(call.speaker, model: model)
                    #endif
                    if call.video {
                        CallControls.camera(call.cameraOn, model: model)
                    }
                    CallControls.end(Text("End", bundle: .module), leave: false, model: model)
                }
            }
        }
    }
}

/// The buttons both call screens have, with the Mac's shortcuts (as
/// FaceTime's: ⇧⌘M mute, ⇧⌘V camera; ⌘⌫ ends).
private enum CallControls {
    @MainActor
    static func mute(_ muted: Bool, model: CallModel) -> some View {
        ActionButton(Text("Mute", bundle: .module), systemImage: muted ? "mic.slash.fill" : "mic.fill", style: .circle, isOn: muted) { model.send(.mute) }
            .keyboardShortcut("m", modifiers: [.shift, .command])
            .accessibilityIdentifier("call.mute")
    }

    @MainActor
    static func speaker(_ on: Bool, model: CallModel) -> some View {
        ActionButton(Text("Speaker", bundle: .module), systemImage: "speaker.wave.2.fill", style: .circle, isOn: on) { model.send(.speaker) }
            .accessibilityIdentifier("call.speaker")
    }

    @MainActor
    static func camera(_ on: Bool, model: CallModel) -> some View {
        ActionButton(Text("Camera", bundle: .module), systemImage: on ? "video.fill" : "video.slash.fill", style: .circle, isOn: on) { model.send(.camera) }
            .keyboardShortcut("v", modifiers: [.shift, .command])
            .accessibilityIdentifier("call.camera")
    }

    @MainActor
    static func end(_ title: Text, leave: Bool, model: CallModel) -> some View {
        ActionButton(title, systemImage: "phone.down.fill", role: .destructive, style: .circle) { model.send(leave ? .leaveGroup : .hangUp) }
            .keyboardShortcut(.delete, modifiers: .command)
            .accessibilityIdentifier("call.end")
    }
}

/// Fold the call into the bar over the app.
private struct MinimizeButton: View {
    let model: CallModel

    var body: some View {
        Button { model.isMinimized = true } label: {
            Image(systemName: "chevron.down")
                .font(.headline)
                .frame(width: 44, height: 44)
                .anotherGlass(in: .circle, interactive: true)
        }
        .buttonStyle(.plain)
        // The Mac's sheet put its focus ring, a blue square, inside the circle.
        .focusEffectDisabled()
        .accessibilityLabel(Text("Minimize", bundle: .module))
        .accessibilityIdentifier("call.minimize")
    }
}

/// Answer: the one green button; Return on the Mac.
private struct AcceptButton: View {
    let video: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: Space.small) {
                Image(systemName: video ? "video.fill" : "phone.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(.positiveFill, in: .circle)
                Text("Accept", bundle: .module).font(.caption)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .frame(width: ActionButton.circleLabelWidth)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("call.accept")
    }
}

/// How the peer's key reached us and the emoji both ends compare.
private struct CallSecurity: View {
    let call: OngoingCall

    var body: some View {
        if !call.isOver, call.omemoTrust != nil || !call.sas.isEmpty {
            VStack(spacing: Space.small) {
                if let trust = call.omemoTrust {
                    Label { verdict(trust) } icon: { Image(systemName: "lock.fill") }
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.75))
                }
                if !call.sas.isEmpty {
                    HStack(spacing: Space.small) {
                        ForEach(Array(call.sas.enumerated()), id: \.offset) { _, entry in
                            VStack(spacing: 2) {
                                Text(verbatim: entry.emoji).font(.title2)
                                Text(verbatim: entry.name).font(.caption2).foregroundStyle(.white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Security emoji: \(call.sas.map(\.name).joined(separator: ", "))", bundle: .module))
                    Text("Compare these with \(call.name). If they differ, someone is between you.", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, Space.regular)
            .accessibilityIdentifier("call.security")
        }
    }

    private func verdict(_ trust: String) -> Text {
        switch trust {
        case "trusted": Text("Verified with a trusted OMEMO key", bundle: .module)
        case "undecided": Text("Encrypted; the OMEMO key is not verified yet", bundle: .module)
        default: Text("Encrypted; the OMEMO key is \(trust)", bundle: .module)
        }
    }
}

/// The person's picture, blurred, over their tone; their tone alone without one.
private struct CallBackdrop: View {
    let avatar: Avatar
    @Environment(\.avatarPictures) private var pictures

    var body: some View {
        ZStack {
            avatar.tone.background
            if let image = avatar.image ?? avatar.account.flatMap({ pictures.image($0, avatar.jid) }) {
                image.resizable().scaledToFill().blur(radius: 60).opacity(0.8)
            }
            Color.black.opacity(0.35)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Group

private struct GroupCallView: View {
    let group: GroupCall
    let title: String
    let model: CallModel

    var body: some View {
        VStack(spacing: Space.regular) {
            HStack {
                MinimizeButton(model: model)
                Spacer()
            }
            VStack(spacing: Space.tight) {
                Text(verbatim: title).font(.title2.weight(.semibold)).lineLimit(1).accessibilityIdentifier("call.group")
                CallWords.people(group.participants.count).font(.subheadline).foregroundStyle(.white.opacity(0.7))
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: Space.medium)], spacing: Space.medium) {
                    ForEach(group.participants) { participant in
                        ParticipantTile(participant: participant)
                    }
                }
            }
            AnotherGlassGroup {
                HStack(alignment: .top, spacing: Space.medium) {
                    CallControls.mute(group.muted, model: model)
                    #if os(iOS)
                    CallControls.speaker(group.speaker, model: model)
                    #endif
                    CallControls.camera(group.cameraOn, model: model)
                    CallControls.end(Text("Leave", bundle: .module), leave: true, model: model)
                }
            }
        }
        .padding(Space.regular)
        .foregroundStyle(.white)
        .background { CallBackdrop(avatar: Avatar(name: title, jid: group.chat.jid, shape: .room)) }
    }
}

/// Someone in the group call: who, and how our leg with them stands.
private struct ParticipantTile: View {
    let participant: GroupCall.Participant

    var body: some View {
        VStack(spacing: Space.small) {
            AvatarView(Avatar(name: participant.nick, jid: participant.jid ?? participant.nick), size: AvatarSize.header * 1.3)
            Text(verbatim: participant.nick).font(.headline).lineLimit(1)
            HStack(spacing: Space.tight) {
                if participant.video { Image(systemName: "video.fill").accessibilityLabel(Text("Camera on", bundle: .module)) }
                leg
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.7))
        }
        .padding(Space.medium)
        .frame(maxWidth: .infinity, minHeight: 160)
        .background(.white.opacity(participant.leg == .connected ? 0.14 : 0.07), in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("call.participant")
    }

    private var leg: Text {
        switch participant.leg {
        case .preparing: Text("Getting ready", bundle: .module)
        case .waiting: Text("Waiting", bundle: .module)
        case .connecting: Text("Connecting…", bundle: .module)
        case .connected: Text("Connected", bundle: .module)
        case .left: Text("Left", bundle: .module)
        case .unreachable: Text("Address hidden", bundle: .module)
        }
    }
}

// MARK: - Words

enum CallWords {
    static func status(_ status: CallModel.Status, now: Date) -> Text {
        switch status {
        case .calling: Text("Calling…", bundle: .module)
        case .ringing: Text("Ringing…", bundle: .module)
        case .connecting: Text("Connecting…", bundle: .module)
        case .incoming(let video): if video { Text("Incoming video call", bundle: .module) } else { Text("Incoming call", bundle: .module) }
        case .connected(let since): since.map { Text(verbatim: AnotherFormat.duration(now.timeIntervalSince($0))) } ?? Text("Connected", bundle: .module)
        case .over(let finish): Self.finish(finish)
        }
    }

    static func finish(_ finish: CallModel.Finish) -> Text {
        switch finish {
        case .ended: Text("Call ended", bundle: .module)
        case .declined: Text("Call declined", bundle: .module)
        case .noAnswer: Text("No answer", bundle: .module)
        case .missed: Text("Missed call", bundle: .module)
        case .answeredElsewhere: Text("Answered on another device", bundle: .module)
        case .connectivity: Text("Could not connect", bundle: .module)
        case .failed: Text("Call failed", bundle: .module)
        }
    }

    static func people(_ count: Int) -> Text {
        if count == 1 { return Text("1 person", bundle: .module) }
        return Text("\(count) people", bundle: .module)
    }
}

#Preview("Audio") {
    CallView(model: CallModel(client: .fixture(Fixtures.callsState("audio"))))
}

#Preview("Video") {
    CallView(model: CallModel(client: .fixture(Fixtures.callsState("video")))) { source in
        AnyView(LinearGradient(colors: source == .remote ? [.teal, .indigo] : [.orange, .pink], startPoint: .top, endPoint: .bottom))
    }
}

#Preview("Incoming") {
    CallView(model: CallModel(client: .fixture(Fixtures.callsState("incoming"))))
}

#Preview("Ended") {
    CallView(model: CallModel(client: .fixture(Fixtures.callsState("ended"))))
}

#Preview("Group") {
    CallView(model: CallModel(client: .fixture(Fixtures.callsState("group"))), groupTitle: { _ in "Hiking club" })
}
