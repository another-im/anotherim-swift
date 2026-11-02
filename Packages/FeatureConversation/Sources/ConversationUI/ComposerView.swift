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
/// microphone (hold to record, slide up to keep recording, left to cancel)
/// that becomes Send once there is something to send. A chat one may not
/// write to shows why instead.
struct ComposerView: View {
    @Environment(ConversationModel.self) private var model
    @FocusState.Binding var focused: Bool
    @State private var text = ""
    @State private var picking = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var recorder = VoiceRecorder()
    @State private var slide = CGSize.zero
    #if os(iOS)
    @State private var shooting = false
    #endif

    var body: some View {
        if let lock = model.header.lock {
            LockedComposer(lock: lock)
        } else {
            VStack(spacing: Space.tight) {
                if !model.mentionSuggestions.isEmpty { suggestions }
                VStack(alignment: .leading, spacing: Space.small) {
                    modeBanner
                    if !model.composer.files.isEmpty { files }
                    if recorder.phase == .idle { inputRow } else { recordingRow }
                }
                .padding(Space.small)
                .anotherGlass(in: .rect(cornerRadius: 24))
            }
            .padding(.horizontal, Space.small)
            .padding(.bottom, Space.small)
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
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { add(urls) }
            }
            #if os(iOS)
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
                }
                #endif
                Button { importing = true } label: { Label { Text("File", bundle: .module) } icon: { Image(systemName: "doc") } }
            } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.medium))
                    .frame(width: 36, height: 36)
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
            .accessibilityIdentifier("composer.field")
            #if os(macOS)
            // Return sends; Shift-Return or Option-Return is a new line.
            .onKeyPress(.return, phases: .down) { press in
                if press.modifiers.contains(.shift) || press.modifiers.contains(.option) { return .ignored }
                Task { await model.send() }
                return .handled
            }
            .onPasteCommand(of: [.fileURL, .image]) { providers in Task { await paste(providers) } }
            #endif

            if model.header.encrypted {
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(height: 36)
                    .accessibilityLabel(Text("Encrypted", bundle: .module))
            }

            if model.composer.canSend {
                Button { Task { await model.send() } } label: {
                    Image(systemName: model.composer.mode.isEdit ? "checkmark" : "arrow.up")
                        .font(.body.weight(.bold))
                        .foregroundStyle(.onAccent)
                        .frame(width: 36, height: 36)
                        .background(.accent, in: .circle)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel(Text("Send", bundle: .module))
                .accessibilityIdentifier("composer.send")
            } else {
                Image(systemName: "mic")
                    .font(.title3)
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
                    .gesture(recordGesture)
                    .accessibilityLabel(Text("Hold to record a voice message", bundle: .module))
                    .accessibilityIdentifier("composer.mic")
            }
        }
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
                Button(role: .destructive) { recorder.cancel() } label: { Image(systemName: "trash") }
                    .accessibilityLabel(Text("Cancel", bundle: .module))
                Button { finishRecording() } label: {
                    Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(.onAccent).frame(width: 36, height: 36).background(.accent, in: .circle)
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
        .frame(minHeight: 36)
    }

    private func finishRecording() {
        guard let (file, length) = recorder.finish() else { return }
        Task { await model.sendVoice(file, duration: length) }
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

    private func banner(symbol: String, title: String, message: MessageItem) -> some View {
        let preview = MessagePreview(message)
        return HStack(spacing: Space.small) {
            Image(systemName: symbol).foregroundStyle(.accent)
            QuoteView(author: title, tint: .accent, snippet: Snippet(preview.text, symbol: preview.symbol), filled: false)
            Button { model.cancelMode() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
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
                            }
                            .buttonStyle(.plain)
                            .offset(x: 4, y: -4)
                            .accessibilityLabel(Text("Remove", bundle: .module))
                        }
                }
            }
            .padding(.top, 4)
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
                    .contentShape(.rect)
                    .padding(.horizontal, Space.medium)
                    .padding(.vertical, Space.tight)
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

private extension Composer.Mode {
    var isEdit: Bool {
        if case .edit = self { return true }
        return false
    }
}

/// Why one cannot write here, where the field would be.
private struct LockedComposer: View {
    let lock: ChatHeader.Lock

    var body: some View {
        Label {
            switch lock {
            case .blocked: Text("You blocked this contact. Unblock them to write.", bundle: .module)
            case .notJoined: Text("You are not in this group.", bundle: .module)
            case .readOnly: Text("Only some members may write here.", bundle: .module)
            case .offline: Text("Waiting for the connection…", bundle: .module)
            }
        } icon: {
            Image(systemName: lock == .offline ? "wifi.slash" : "lock")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(Space.medium)
        .anotherGlass(in: .rect(cornerRadius: 24))
        .padding(Space.small)
    }
}
