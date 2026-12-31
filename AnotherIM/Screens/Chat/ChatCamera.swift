import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// the mac's camera, after the system one on ios: live picture, shutter, then retake or use photo
struct ChatMacCamera: View {
    let onCapture: @MainActor (URL) -> Void
    let onCancel: @MainActor () -> Void
    let onError: @MainActor (any Error) -> Void

    @StateObject private var model = ChatCameraModel()

    var body: some View {
        VStack(spacing: 0) {
            picture
            bar
        }
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        .task {
            await model.start()
        }
        .onDisappear {
            model.stop()
        }
    }
}

private extension ChatMacCamera {
    var picture: some View {
        ZStack {
            Color.black
            if let still = model.still {
                Image(uiImage: still)
                    .resizable()
                    .scaledToFit()
            } else if let preview = model.preview {
                ChatCameraPreview(previewLayer: preview)
                    .allowsHitTesting(false)
            }
            switch model.state {
            case .starting:
                ProgressView()
                    .tint(.white)

            case .noCamera:
                notice(String(localized: "Chat.camera.none", defaultValue: "No camera"))

            case .failed:
                notice(String(localized: "Chat.camera.failed", defaultValue: "The camera did not start"))

            case .live, .taken:
                EmptyView()
            }
            Color.white
                .opacity(model.flash ? 0.8 : 0)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    func notice(_ text: String) -> some View {
        VStack(spacing: SharedStyle.Space.x12) {
            Image(systemName: "video.slash")
                .font(SharedStyle.Fonts.title2)
            Text(text)
                .font(SharedStyle.Fonts.callout)
        }
        .foregroundStyle(.white.opacity(0.7))
    }

    var bar: some View {
        ZStack {
            HStack {
                leading
                Spacer()
                trailing
            }
            if model.state != .taken {
                shutter
            }
        }
        .frame(height: 66)
        .padding(.horizontal, SharedStyle.Space.x20)
        .padding(.vertical, SharedStyle.Space.x16)
    }

    @ViewBuilder
    var leading: some View {
        if model.state == .taken {
            barButton(String(localized: "Chat.camera.retake", defaultValue: "Retake"), action: model.retake)
                .keyboardShortcut(.cancelAction)
        } else {
            barButton(String(localized: .globalCancel), action: onCancel)
                .keyboardShortcut(.cancelAction)
        }
    }

    @ViewBuilder
    var trailing: some View {
        if model.state == .taken {
            barButton(String(localized: "Chat.camera.use", defaultValue: "Use Photo"), action: use)
                .keyboardShortcut(.defaultAction)
                .disabled(model.still == nil)
        } else if model.cameras.count > 1 {
            Menu {
                Picker(String(localized: "Chat.camera.choose", defaultValue: "Camera"), selection: cameraSelection) {
                    ForEach(model.cameras) { camera in
                        Text(camera.name).tag(Optional(camera.id))
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(SharedStyle.Fonts.glyph)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel(String(localized: "Chat.camera.choose", defaultValue: "Camera"))
        }
    }

    func barButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(.white)
                .padding(.vertical, SharedStyle.Space.x8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var shutter: some View {
        Button(action: model.shoot) {
            ZStack {
                Circle()
                    .stroke(.white, lineWidth: 4)
                    .frame(width: 66, height: 66)
                Circle()
                    .fill(.white)
                    .frame(width: 54, height: 54)
            }
            .contentShape(Circle())
        }
        .buttonStyle(ShutterButtonStyle())
        .disabled(model.state != .live)
        .opacity(model.state == .live ? 1 : 0.4)
        .keyboardShortcut(.defaultAction)
        .accessibilityLabel(String(localized: "Chat.camera.shoot", defaultValue: "Take Photo"))
    }

    var cameraSelection: Binding<String?> {
        Binding(
            get: { model.currentID },
            set: { id in
                if let id { model.use(id) }
            }
        )
    }

    func use() {
        do {
            onCapture(try model.write())
        } catch {
            onError(error)
        }
    }
}

private struct ShutterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: SharedStyle.Motion.quick), value: configuration.isPressed)
    }
}

@MainActor
private final class ChatCameraModel: ObservableObject {
    enum State {
        case starting
        case live
        case taken
        case noCamera
        case failed
    }

    struct Camera: Identifiable, Hashable {
        let id: String
        let name: String
    }

    @Published private(set) var state = State.starting
    @Published private(set) var cameras: [Camera] = []
    @Published private(set) var currentID: String?
    @Published private(set) var preview: AVCaptureVideoPreviewLayer?
    @Published private(set) var still: UIImage?
    @Published private(set) var flash = false

    private var engine: ChatCameraEngine?
    private var photo: Data?

    func start() async {
        let found = ChatCameraEngine.cameras()
        cameras = found.map { Camera(id: $0.uniqueID, name: $0.localizedName) }
        guard let first = found.first else {
            state = .noCamera
            return
        }
        // made off the main thread: binding the preview layer waits on the session's lock
        let engine = await Task.detached(priority: .userInitiated) {
            ChatCameraEngine()
        }.value
        self.engine = engine
        preview = engine.previewLayer
        await switchTo(first.uniqueID)
    }

    func stop() {
        guard let engine else { return }
        Task { await engine.stop() }
    }

    func use(_ id: String) {
        guard id != currentID, state == .live || state == .failed else { return }
        state = .starting
        Task { await switchTo(id) }
    }

    func shoot() {
        guard state == .live, let engine else { return }
        state = .taken
        flash = true
        withAnimation(.easeOut(duration: SharedStyle.Motion.slow)) {
            flash = false
        }
        Task {
            do {
                let data = try await engine.capture()
                guard let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.9) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                photo = jpeg
                still = image
                await engine.stop()
            } catch {
                state = .live
            }
        }
    }

    func retake() {
        guard state == .taken, let engine else { return }
        still = nil
        photo = nil
        state = .starting
        Task {
            state = await engine.resume() ? .live : .failed
        }
    }

    func write() throws -> URL {
        guard let photo else { throw CocoaError(.fileNoSuchFile) }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString.lowercased())
            .appendingPathExtension("jpg")
        try photo.write(to: url, options: .atomic)
        return url
    }

    private func switchTo(_ id: String) async {
        guard let engine else { return }
        let started = await engine.start(cameraID: id)
        currentID = id
        state = started ? .live : .failed
    }
}

private final class ChatCameraEngine: NSObject, @unchecked Sendable {
    let previewLayer: AVCaptureVideoPreviewLayer

    private let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "im.another.chat-camera")
    private var input: AVCaptureDeviceInput?
    private var captures: [Int64: PhotoCapture] = [:]

    override init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspect
        super.init()
    }

    static func cameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        ).devices
    }

    func start(cameraID: String) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                continuation.resume(returning: configure(cameraID))
            }
        }
    }

    func resume() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if !session.isRunning { session.startRunning() }
                continuation.resume(returning: session.isRunning)
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if session.isRunning { session.stopRunning() }
                continuation.resume()
            }
        }
    }

    func capture() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                let settings = output.availablePhotoCodecTypes.contains(.jpeg)
                    ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                    : AVCapturePhotoSettings()
                let id = settings.uniqueID
                let capture = PhotoCapture { [weak self] result in
                    self?.queue.async { self?.captures[id] = nil }
                    continuation.resume(with: result)
                }
                captures[id] = capture
                output.capturePhoto(with: settings, delegate: capture)
            }
        }
    }

    private func configure(_ cameraID: String) -> Bool {
        guard
            let device = AVCaptureDevice(uniqueID: cameraID),
            let newInput = try? AVCaptureDeviceInput(device: device)
        else {
            return false
        }
        session.beginConfiguration()
        if let input { session.removeInput(input) }
        session.sessionPreset = .photo
        guard session.canAddInput(newInput) else {
            if let input { session.addInput(input) }
            session.commitConfiguration()
            return false
        }
        session.addInput(newInput)
        input = newInput
        if !session.outputs.contains(output), session.canAddOutput(output) {
            session.addOutput(output)
        }
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
        return session.isRunning
    }
}

private final class PhotoCapture: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let done: (Result<Data, any Error>) -> Void

    init(done: @escaping (Result<Data, any Error>) -> Void) {
        self.done = done
    }

    func photoOutput(_: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        if let error {
            done(.failure(error))
        } else if let data = photo.fileDataRepresentation() {
            done(.success(data))
        } else {
            done(.failure(CocoaError(.fileReadUnknown)))
        }
    }
}

private struct ChatCameraPreview: UIViewRepresentable {
    let previewLayer: AVCaptureVideoPreviewLayer

    func makeUIView(context _: Context) -> ChatCameraPreviewView {
        ChatCameraPreviewView(previewLayer: previewLayer)
    }

    func updateUIView(_: ChatCameraPreviewView, context _: Context) {}
}

private final class ChatCameraPreviewView: UIView {
    let previewLayer: AVCaptureVideoPreviewLayer

    init(previewLayer: AVCaptureVideoPreviewLayer) {
        self.previewLayer = previewLayer
        super.init(frame: .zero)
        backgroundColor = .black
        layer.addSublayer(previewLayer)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
    }
}

/// the system camera, photo or video
struct ChatSystemCamera: UIViewControllerRepresentable {
    let onCapture: @MainActor (URL) -> Void
    let onCancel: @MainActor () -> Void
    let onError: @MainActor (any Error) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        if UIImagePickerController.isCameraDeviceAvailable(.rear) {
            picker.cameraDevice = .rear
        }
        let availableTypes = Set(UIImagePickerController.availableMediaTypes(for: .camera) ?? [])
        let requestedTypes = [UTType.image.identifier, UTType.movie.identifier]
            .filter(availableTypes.contains)
        if !requestedTypes.isEmpty {
            picker.mediaTypes = requestedTypes
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: ChatSystemCamera

        init(parent: ChatSystemCamera) {
            self.parent = parent
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) {
            parent.onCancel()
        }

        func imagePickerController(
            _: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            do {
                let url: URL
                if
                    info[.mediaType] as? String == UTType.movie.identifier,
                    let sourceURL = info[.mediaURL] as? URL
                {
                    let fileExtension = sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension
                    url = temporaryURL(fileExtension: fileExtension)
                    try FileManager.default.copyItem(at: sourceURL, to: url)
                } else {
                    guard
                        let image = info[.originalImage] as? UIImage,
                        let data = image.jpegData(compressionQuality: 0.9)
                    else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    url = temporaryURL(fileExtension: "jpg")
                    try data.write(to: url, options: .atomic)
                }
                parent.onCapture(url)
            } catch {
                parent.onError(error)
            }
        }

        private func temporaryURL(fileExtension: String) -> URL {
            FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString.lowercased())
                .appendingPathExtension(fileExtension)
        }
    }
}
