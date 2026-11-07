import AnotherComponents
import AnotherDesign
import AnotherModels
import ConversationCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The composer, floating over the transcript on the glass: what it answers
/// or edits, the files going with it, @-suggestions in a room; the field
/// growing to six lines; "+" for photos, the camera and files; the
/// camera (a phone's) and the microphone (hold to record, slide up to keep
/// recording, left to cancel) that give way to Send once there is something
/// to send (its menu: without a sound); an open lock when the chat is not
/// encrypted. A chat one may not write to shows why instead, and the way back
/// when there is one (Unblock, Join).
struct ComposerView: View {
    @Environment(ConversationModel.self) private var model
    @FocusState.Binding var focused: Bool
    @State private var scheduling = false
    @State private var choosingSticker = false
    @State private var recordingNote = false
    @State private var text = ""
    @State private var picking = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var recorder = VoiceRecorder()
    @State private var slide = CGSize.zero
    /// The visual size of the round controls; their hit area is never under 44.
    @ScaledMetric(relativeTo: .body) private var control: CGFloat = 36
    #if os(iOS)
    @State private var shooting = false
    #endif

    var body: some View {
        if let lock = model.header.lock {
            LockedComposer(lock: lock)
        } else {
            AnotherGlassGroup { VStack(spacing: Space.tight) {
                if !model.mentionSuggestions.isEmpty { suggestions }
                if !model.quickResponses.isEmpty { responses }
                VStack(alignment: .leading, spacing: Space.small) {
                    modeBanner
                    if let url = model.previewLink { linkChip(url) }
                    if !model.composer.files.isEmpty { files }
                    if recorder.phase == .idle { inputRow } else { recordingRow }
                }
                .padding(Space.small)
                .anotherGlass(in: .rect(cornerRadius: 24))
            } }
            // Clear of the Mac window's round corners.
            #if os(macOS)
            .padding(.horizontal, Space.medium)
            .padding(.bottom, Space.medium)
            #else
            .padding(.horizontal, Space.small)
            .padding(.bottom, Space.small)
            #endif
            .onChange(of: text) { _, new in
                if new != model.composer.text { model.textChanged(new) }
            }
            .onChange(of: model.composer.text) { _, new in
                if new != text { text = new }
            }
            .onAppear { text = model.composer.text }
            .photosPicker(isPresented: $picking, selection: $photos, maxSelectionCount: 10, matching: .any(of: [.images, .videos]))
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                photos = []
                Task { await add(items) }
            }
            .sheet(isPresented: $choosingSticker) { StickerSheet(model: model) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { add(urls) }
            }
            #if os(iOS)
            .sheet(isPresented: $recordingNote) {
                VideoNoteSheet { file, length in Task { await model.sendVideoNote(file, duration: length) } }
            }
            .fullScreenCover(isPresented: $shooting) {
                CameraPicker { url in
                    shooting = false
                    if let url { add([url]) }
                }
                    .ignoresSafeArea()
            }
            #endif
        }
    }

    // MARK: Pieces

    private var inputRow: some View {
        HStack(alignment: .bottom, spacing: Space.small) {
            Menu {
                Button { picking = true } label: { Label { Text("Photos and videos", bundle: .module) } icon: { Image(systemName: "photo.on.rectangle") } }
                #if os(iOS)
                if Platform.hasCamera {
                    Button { shooting = true } label: { Label { Text("Camera", bundle: .module) } icon: { Image(systemName: "camera") } }
                    Button { recordingNote = true } label: { Label { Text("Video Message", bundle: .module) } icon: { Image(systemName: "video.circle") } }
                }
                #endif
                if model.filesAllowed {
                    Button { importing = true } label: { Label { Text("File", bundle: .module) } icon: { Image(systemName: "doc") } }
                }
                Button { choosingSticker = true } label: { Label { Text("Sticker", bundle: .module) } icon: { Image(systemName: "face.smiling") } }
            } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.medium))
                    .frame(width: control, height: control)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .menuIndicator(.hidden)
            #if os(macOS)
            .menuStyle(.button)
            .buttonStyle(.borderless)
            #else
            .buttonStyle(.plain)
            #endif
            .accessibilityLabel(Text("Attach", bundle: .module))
            .accessibilityIdentifier("composer.attach")

            TextField(text: $text, axis: .vertical) {
                Text(model.composer.files.isEmpty ? "Message" : "Caption", bundle: .module)
            }
            .textFieldStyle(.plain)
            .lineLimit(1 ... 6)
            .focused($focused)
            .padding(.vertical, 8)
            // As tall as the controls, so one line sits on their middle.
            .frame(minHeight: 44)
            .accessibilityIdentifier("composer.field")
            #if os(macOS)
            // Return sends; Shift-Return or Option-Return is a new line; while
            // an input method composes (marked text), Return is the input method's.
            .onKeyPress(.return, phases: .down) { press in
                if press.modifiers.contains(.shift) || press.modifiers.contains(.option) || Platform.isComposingText { return .ignored }
                Task { await model.send() }
                return .handled
            }
            .onPasteCommand(of: [.fileURL, .image]) { providers in Task { await paste(providers) } }
            #endif

            // Encryption is the rule: only its absence is shown.
            if !model.header.encrypted {
                Image(systemName: "lock.open")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(height: 44)
                    .accessibilityLabel(Text("Not encrypted", bundle: .module))
            }

            if model.composer.canSend {
                Button { Task { await model.send() } } label: {
                    Image(systemName: model.composer.mode.isEdit ? "checkmark" : "arrow.up")
                        .font(.body.weight(.bold))
                        .foregroundStyle(.onAccent)
                        .frame(width: control, height: control)
                        .background(.accent, in: .circle)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
                .contextMenu {
                    if !model.composer.mode.isEdit {
                        Button { Task { await model.send(silent: true) } } label: {
                            Label { Text("Send without sound", bundle: .module) } icon: { Image(systemName: "bell.slash") }
                        }
                    }
                    if model.canSchedule {
                        Button { scheduling = true } label: {
                            Label { Text("Schedule…", bundle: .module) } icon: { Image(systemName: "calendar.badge.clock") }
                        }
                    }
                }
                .sheet(isPresented: $scheduling) {
                    ScheduleSheet(limit: model.header.scheduleLimit) { date in Task { await model.send(at: date) } }
                }
                .accessibilityLabel(model.composer.mode.isEdit ? Text("Save", bundle: .module) : Text("Send", bundle: .module))
                .accessibilityIdentifier("composer.send")
            } else {
                #if os(iOS)
                if Platform.hasCamera { camera }
                #endif
                microphone
            }
        }
    }

    private var micGlyph: some View {
        Image(systemName: "mic")
            .font(.title3)
            .frame(width: control, height: control)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
    }

    /// Hold to record on a phone; a click on the Mac, and VoiceOver's
    /// activation, record until Send or Cancel (the locked mode).
    @ViewBuilder private var microphone: some View {
        #if os(macOS)
        Button(action: recordLocked) { micGlyph }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Record a voice message", bundle: .module))
            .accessibilityIdentifier("composer.mic")
        #else
        micGlyph
            .gesture(recordGesture)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text("Record a voice message", bundle: .module))
            .accessibilityHint(Text("Records until you send or cancel it. Without VoiceOver, hold to record.", bundle: .module))
            .accessibilityAction { recordLocked() }
            .accessibilityIdentifier("composer.mic")
        #endif
    }

    private func recordLocked() {
        Task { if await recorder.start() { recorder.lock() } }
    }

    /// Hold to record; up past 60 points keeps it on, left past 80 throws it away.
    private var recordGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if recorder.phase == .idle, slide == .zero {
                    slide = CGSize(width: 0.1, height: 0)
                    Task { _ = await recorder.start() }
                }
                slide = value.translation
                if value.translation.height < -60 { recorder.lock() }
                if value.translation.width < -80, recorder.phase == .recording { recorder.cancel() }
            }
            .onEnded { _ in
                slide = .zero
                if recorder.phase == .recording { finishRecording() }
            }
    }

    private var recordingRow: some View {
        HStack(spacing: Space.medium) {
            Image(systemName: "record.circle").foregroundStyle(.negative).symbolEffect(.pulse)
            Text(verbatim: duration(recorder.elapsed)).monospacedDigit()
            Spacer()
            if recorder.phase == .locked {
                Button(role: .destructive) { recorder.cancel() } label: { Image(systemName: "trash").frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Cancel", bundle: .module))
                Button { finishRecording() } label: {
                    Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(.onAccent)
                        .frame(width: control, height: control).background(.accent, in: .circle)
                        .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Send", bundle: .module))
            } else {
                Label { Text("Slide left to cancel, up to lock", bundle: .module) } icon: { Image(systemName: "chevron.left") }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .offset(x: min(0, slide.width))
            }
        }
        .frame(minHeight: 44)
    }

    private func finishRecording() {
        guard let (file, length) = recorder.finish() else { return }
        Task {
            // Ogg Opus, as Conversations and Telegram take a voice note; the AAC recording if the codec fails.
            let note = await Task.detached { (try? OpusCodec.oggOpus(from: file)) ?? file }.value
            await model.sendVoice(note, duration: length)
        }
    }

    @ViewBuilder
    private var modeBanner: some View {
        switch model.composer.mode {
        case .new:
            EmptyView()

        case .reply(let message):
            banner(symbol: "arrowshape.turn.up.left", title: message.sender.isMe ? String(localized: "You", bundle: .module) : message.sender.name, message: message)

        case .edit(let message):
            banner(symbol: "pencil", title: String(localized: "Editing", bundle: .module), message: message)
        }
    }

    /// A bot's suggested replies; each chip sends its value, shown beside
    /// the label when the two differ, so no unseen words go.
    private var responses: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.small) {
                ForEach(model.quickResponses, id: \.self) { response in
                    Button { Task { await model.send(response) } } label: {
                        let differs = response.value.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(response.label.trimmingCharacters(in: .whitespaces)) != .orderedSame
                        Text(verbatim: differs ? "\(response.label) · \(response.value)" : response.label).lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, Space.small)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("composer.responses")
    }

    /// The words' link: Show Preview fetches what will go with it, the cross
    /// sends it without one. Nothing is fetched until asked.
    private func linkChip(_ url: URL) -> some View {
        HStack(spacing: Space.small) {
            Image(systemName: "link").foregroundStyle(.accent)
            if let preview = model.linkPreview, preview.url == url {
                QuoteView(
                    author: preview.title.isEmpty ? (url.host ?? url.absoluteString) : preview.title, tint: .accent,
                    snippet: Snippet(preview.summary.isEmpty ? preview.site : preview.summary, symbol: nil), filled: false
                )
            } else {
                Text(verbatim: url.host ?? url.absoluteString).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: Space.small)
                if model.isFetchingPreview {
                    ProgressView().controlSize(.small)
                } else {
                    Button { Task { await model.showPreview() } } label: { Text("Show Preview", bundle: .module) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier("composer.preview.show")
                }
            }
            Button { model.declinePreview() } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Send without a preview", bundle: .module))
            .accessibilityIdentifier("composer.preview.decline")
        }
        .padding(.horizontal, Space.tight)
    }

    private func banner(symbol: String, title: String, message: MessageItem) -> some View {
        let preview = MessagePreview(message)
        return HStack(spacing: Space.small) {
            Image(systemName: symbol).foregroundStyle(.accent)
            QuoteView(author: title, tint: .accent, snippet: Snippet(preview.text, symbol: preview.symbol), filled: false)
            Button { model.cancelMode() } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(Text("Cancel", bundle: .module))
        }
        .padding(.horizontal, Space.tight)
    }

    private var files: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.small) {
                ForEach(model.composer.files) { file in
                    FileTile(name: file.name, mime: file.mime, size: file.size)
                        .padding(Space.small)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 12))
                        .overlay(alignment: .topTrailing) {
                            Button { model.composer.files.removeAll { $0.id == file.id } } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                    .frame(width: 44, height: 44).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .offset(x: 14, y: -14)
                            .accessibilityLabel(Text("Remove", bundle: .module))
                        }
                }
            }
            .padding(.top, 14)
            .padding(.trailing, 14)
        }
        .scrollIndicators(.hidden)
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.mentionSuggestions.prefix(5)) { member in
                Button { model.complete(member) } label: {
                    HStack {
                        AvatarView(Avatar(name: member.nick, jid: member.jid ?? "\(model.chat.jid)/\(member.nick)"), size: AvatarSize.small)
                        Text(verbatim: member.nick)
                        Spacer()
                    }
                    .padding(.horizontal, Space.medium)
                    .padding(.vertical, Space.tight)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, Space.tight)
        .anotherGlass(in: .rect(cornerRadius: 16))
    }

    // MARK: Files

    private func add(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let type = item.supportedContentTypes.first { $0.conforms(to: .image) || $0.conforms(to: .movie) } ?? .data
            let name = "\(type.conforms(to: .movie) ? "video" : "photo")-\(Int(Date().timeIntervalSince1970)).\(type.preferredFilenameExtension ?? "bin")"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(type.preferredFilenameExtension ?? "bin")
            guard (try? data.write(to: url)) != nil else { continue }
            model.composer.files.append(OutgoingFile(url: url, name: name, mime: type.preferredMIMEType ?? "application/octet-stream", size: Int64(data.count)))
        }
    }

    /// Files from the importer, a drop or the clipboard: copied out of their sandbox first.
    func add(_ urls: [URL]) {
        model.composer.files += ConversationView.outgoing(urls)
    }

    #if os(macOS)
    private func paste(_ providers: [NSItemProvider]) async {
        for provider in providers {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
               let fileURL = URL(dataRepresentation: url, relativeTo: nil) {
                add([fileURL])
            } else if let data = try? await provider.loadItem(forTypeIdentifier: UTType.png.identifier) as? Data {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("pasted-\(UUID().uuidString).png")
                if (try? data.write(to: url)) != nil { add([url]) }
            }
        }
    }
    #endif
}

#if os(iOS)
private extension ComposerView {
    /// The camera beside the microphone while there is nothing to send: the "+" menu's Camera.
    var camera: some View {
        Button { shooting = true } label: {
            Image(systemName: "camera")
                .font(.title3)
                .frame(width: control, height: control)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Camera", bundle: .module))
        .accessibilityIdentifier("composer.camera")
    }
}
#endif

private extension Composer.Mode {
    var isEdit: Bool {
        if case .edit = self { return true }
        return false
    }
}

/// Why one cannot write here, where the field would be, and the way back:
/// Unblock, or Join a room we are out of (asking for a password or another
/// nick when the room said so). A ban or a room that is gone has none.
private struct LockedComposer: View {
    let lock: ChatHeader.Lock
    @Environment(ConversationModel.self) private var model
    @State private var asking: RoomRefusal?
    @State private var answer = ""

    var body: some View {
        HStack(spacing: Space.medium) {
            Label { reason } icon: { Image(systemName: symbol) }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            switch lock {
            case .blocked:
                Button { Task { await model.unblock() } } label: { Text("Unblock", bundle: .module) }
                    .prominentButton()
                    .accessibilityIdentifier("composer.unblock")

            case .notJoined where model.header.roomExit?.isFinal != true:
                Button(action: join) { Text("Join", bundle: .module) }
                    .prominentButton()
                    .accessibilityIdentifier("composer.join")

            default:
                EmptyView()
            }
        }
        .padding(Space.medium)
        .anotherGlass(in: .rect(cornerRadius: 24))
        .padding(Space.small)
        .alert(asking == .password ? Text("Password", bundle: .module) : Text("Your nickname in this group", bundle: .module), isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            if asking == .password {
                SecureField(text: $answer) { Text("Password", bundle: .module) }
            } else {
                TextField(text: $answer) { Text("Nickname", bundle: .module) }
            }
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button {
                let words = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                let password = asking == .password
                Task {
                    if password {
                        await model.rejoin(password: words)
                    } else if !words.isEmpty {
                        await model.rejoin(nick: words)
                    }
                }
            } label: { Text("Join", bundle: .module) }
        } message: {
            reason
        }
    }

    private func join() {
        if case .refused(let refusal) = model.header.roomExit, refusal == .password || refusal == .nickTaken {
            answer = ""
            asking = refusal
        } else {
            Task { await model.rejoin() }
        }
    }

    private var symbol: String {
        switch lock {
        case .offline: "wifi.slash"
        case .blocked: "hand.raised"
        default: "lock"
        }
    }

    private var reason: Text {
        switch lock {
        case .blocked: Text("You blocked this contact.", bundle: .module)
        case .notJoined: Text(verbatim: Self.text(model.header.roomExit ?? .left))
        case .readOnly: Text("Only some members may write here.", bundle: .module)
        case .offline: Text("Waiting for the connection…", bundle: .module)
        }
    }

    /// Why we are out of the room, with who did it and their words when the room said.
    static func text(_ exit: RoomExit) -> String {
        switch exit {
        case .left:
            return String(localized: "You are not in this group.", bundle: .module)

        case .kicked(let actor, let reason):
            return (actor.isEmpty ? String(localized: "You were removed from this group.", bundle: .module) : String(localized: "\(actor) removed you from this group.", bundle: .module)) + quoted(reason)

        case .banned(let actor, let reason):
            return (actor.isEmpty ? String(localized: "You were banned from this group.", bundle: .module) : String(localized: "\(actor) banned you from this group.", bundle: .module)) + quoted(reason)

        case .destroyed(let reason):
            return String(localized: "This group was closed.", bundle: .module) + quoted(reason)

        case .membershipRevoked:
            return String(localized: "Your membership of this group was taken away.", bundle: .module)

        case .becameMembersOnly:
            return String(localized: "This group is now for members only.", bundle: .module)

        case .serviceShutdown:
            return String(localized: "The group service shut down.", bundle: .module)

        case .refused(let refusal):
            switch refusal {
            case .password: return String(localized: "This group needs a password.", bundle: .module)
            case .nickTaken: return String(localized: "Someone in this group already uses your nickname.", bundle: .module)
            case .membersOnly: return String(localized: "This group is for members only.", bundle: .module)
            case .banned: return String(localized: "You are banned from this group.", bundle: .module)
            case .notFound: return String(localized: "This group does not exist.", bundle: .module)
            case .unavailable: return String(localized: "The group is not taking anyone right now.", bundle: .module)
            case .timeout: return String(localized: "The group did not answer.", bundle: .module)
            case .notAllowed: return String(localized: "The server does not allow this.", bundle: .module)
            case .other(let words): return words.isEmpty ? String(localized: "Could not join the group.", bundle: .module) : String(localized: "Could not join: \(words)", bundle: .module)
            }
        }
    }

    private static func quoted(_ reason: String) -> String {
        reason.isEmpty ? "" : " “\(reason)”"
    }
}

/// When the message goes: an hour from now, tonight, tomorrow morning, or a
/// time picked, up to the scheduler's horizon.
struct ScheduleSheet: View {
    let limit: Date?
    let onPick: (Date) -> Void
    @State private var date = Date.now.addingTimeInterval(3600)
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(presets, id: \.self) { preset in
                        Button { pick(preset) } label: {
                            Text(preset, format: .dateTime.weekday(.wide).hour().minute()).foregroundStyle(.primary)
                        }
                    }
                }
                Section {
                    DatePicker(selection: $date, in: Date.now.addingTimeInterval(60)...(limit ?? .distantFuture)) {
                        Text("Send at", bundle: .module)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(Text("Schedule", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { pick(date) } label: { Text("Schedule", bundle: .module) }
                        .accessibilityIdentifier("composer.schedule")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// In an hour, at 9 tonight (while ahead), tomorrow at 9.
    private var presets: [Date] {
        let calendar = Calendar.current
        let now = Date.now
        var out = [now.addingTimeInterval(3600)]
        if let tonight = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: now), tonight > now.addingTimeInterval(3600) { out.append(tonight) }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) { out.append(morning) }
        return out.filter { date in limit.map { date <= $0 } ?? true }
    }

    private func pick(_ date: Date) {
        onPick(date)
        dismiss()
    }
}
