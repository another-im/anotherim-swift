import AVFoundation
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum ChatAttachmentSelection: Equatable {
    case photo(String)
    case file(URL, temporary: Bool)
}

struct ChatAttachmentPicker: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var selection: [ChatAttachmentSelection]
    let maximumSelectionCount: Int
    let allowsFiles: Bool
    let onLimitReached: @MainActor () -> Void
    let onError: @MainActor (any Error) -> Void

    @State private var source = Source.media
    @State private var assets: [PHAsset] = []
    @State private var showsFilePicker = false
    @State private var showsCamera = false
    @State private var dismissAfterCamera = false
    @State private var cameraAuthorized = false
    @State private var cameraSession: ChatCameraSession?
    @State private var photoLibraryObserver = ChatPhotoLibraryObserver()

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            mediaGrid
        }
        .fileImporter(
            isPresented: $showsFilePicker,
            allowedContentTypes: [.item],
            allowsMultipleSelection: remainingSelectionCount > 1,
            onCompletion: handleFileSelection
        )
        .fullScreenCover(isPresented: $showsCamera, onDismiss: cameraDismissed) {
            ChatSystemCamera(
                onCapture: cameraCaptured,
                onCancel: {
                    showsCamera = false
                },
                onError: { error in
                    onError(error)
                    showsCamera = false
                }
            )
            .ignoresSafeArea()
        }
        .onAppear {
            photoLibraryObserver.start {
                loadAssets()
            }
        }
        .task {
            await prepareSources()
        }
        .onDisappear {
            photoLibraryObserver.stop()
            Task {
                if let cameraSession {
                    await cameraSession.stop()
                }
            }
        }
    }
}

private extension ChatAttachmentPicker {
    enum Source: Hashable {
        case media
        case files
    }

    var header: some View {
        HStack(spacing: SharedStyle.Spacing.medium) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(SharedStyle.Fonts.body2)
                    .frame(width: 32, height: 32)
                    .materialBackground(cornerRadius: 16)
            }
            .foregroundStyle(SharedStyle.Colors.Text.main)

            Spacer()

            if allowsFiles {
                Picker("Attachment source", selection: $source) {
                    Text("Media")
                        .tag(Source.media)
                    Text("Files")
                        .tag(Source.files)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
                .onChange(of: source) { _, newSource in
                    guard newSource == .files else { return }
                    source = .media
                    guard remainingSelectionCount > 0 else {
                        onLimitReached()
                        return
                    }
                    showsFilePicker = true
                }
            } else {
                Text("Media")
                    .font(SharedStyle.Fonts.body2)
            }

            Spacer()

            Color.clear
                .frame(width: 32, height: 32)
        }
        .padding(.horizontal, SharedStyle.Padding.default)
        .padding(.vertical, SharedStyle.Padding.small)
    }

    @ViewBuilder
    var mediaGrid: some View {
        if assets.isEmpty, !cameraAuthorized {
            ContentUnavailableView("No Media Access", systemImage: "photo")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(minimum: 0), spacing: 2),
                        count: 3
                    ),
                    spacing: 2
                ) {
                    if cameraAuthorized {
                        cameraTile
                    }
                    ForEach(assets, id: \.localIdentifier) { asset in
                        mediaTile(asset)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    var cameraTile: some View {
        Button(action: openCamera) {
            ZStack {
                Color.black
                if let cameraSession {
                    ChatCameraPreview(session: cameraSession.session)
                }
                Image(systemName: "camera.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .clipped()
        }
        .buttonStyle(.plain)
    }

    func mediaTile(_ asset: PHAsset) -> some View {
        Button {
            toggle(asset)
        } label: {
            GeometryReader { geometry in
                ZStack(alignment: .topTrailing) {
                    ChatPhotoThumbnail(asset: asset)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()

                    if asset.mediaType == .video {
                        Image(systemName: "video.fill")
                            .font(SharedStyle.Fonts.sub1)
                            .foregroundStyle(.white)
                            .padding(6)
                            .shadow(radius: 2)
                            .frame(
                                maxWidth: .infinity,
                                maxHeight: .infinity,
                                alignment: .bottomTrailing
                            )
                    }

                    if selectionIndex(for: asset) != nil {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(.black.opacity(0.65)))
                            .overlay(Circle().stroke(.white, lineWidth: 1))
                            .padding(6)
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
        }
        .buttonStyle(.plain)
    }

    var remainingSelectionCount: Int {
        max(0, maximumSelectionCount - selection.count)
    }

    func selectionIndex(for asset: PHAsset) -> Int? {
        selection.firstIndex {
            guard case .photo(let identifier) = $0 else { return false }
            return identifier == asset.localIdentifier
        }
    }

    func toggle(_ asset: PHAsset) {
        if let index = selectionIndex(for: asset) {
            selection.remove(at: index)
            return
        }
        guard remainingSelectionCount > 0 else {
            onLimitReached()
            return
        }
        selection.append(.photo(asset.localIdentifier))
    }

    func prepareSources() async {
        let photoStatus = await requestPhotoAuthorization()
        if photoStatus == .authorized || photoStatus == .limited {
            loadAssets()
        }

        guard
            UIImagePickerController.isSourceTypeAvailable(.camera),
            AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil
        else {
            return
        }
        let cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
        switch cameraStatus {
        case .authorized:
            cameraAuthorized = true

        case .notDetermined:
            cameraAuthorized = await AVCaptureDevice.requestAccess(for: .video)

        default:
            cameraAuthorized = false
        }
        if cameraAuthorized {
            let cameraSession = await Task.detached(priority: .userInitiated) {
                ChatCameraSession()
            }.value
            self.cameraSession = cameraSession
            cameraSession.start()
        }
    }

    func requestPhotoAuthorization() async -> PHAuthorizationStatus {
        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard currentStatus == .notDetermined else { return currentStatus }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
    }

    func loadAssets() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        let result = PHAsset.fetchAssets(with: options)
        var loaded: [PHAsset] = []
        loaded.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            loaded.append(asset)
        }
        assets = loaded
    }

    func openCamera() {
        Task { @MainActor in
            if let cameraSession {
                await cameraSession.stop()
            }
            showsCamera = true
        }
    }

    func cameraCaptured(_ url: URL) {
        guard remainingSelectionCount > 0 else {
            try? FileManager.default.removeItem(at: url)
            onLimitReached()
            showsCamera = false
            return
        }
        selection.append(.file(url, temporary: true))
        dismissAfterCamera = true
        showsCamera = false
    }

    func cameraDismissed() {
        if dismissAfterCamera {
            dismissAfterCamera = false
            dismiss()
        } else if cameraAuthorized {
            cameraSession?.start()
        }
    }

    func handleFileSelection(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            let availableCount = remainingSelectionCount
            let selected = Array(urls.prefix(availableCount))
            if urls.count > availableCount {
                onLimitReached()
            }
            guard !selected.isEmpty else { return }
            selection.append(contentsOf: selected.map {
                .file($0, temporary: false)
            })
            dismiss()

        case .failure(let error):
            onError(error)
        }
    }
}

private struct ChatPhotoThumbnail: View {
    let asset: PHAsset

    @State private var image: UIImage?
    @State private var requestID = PHInvalidImageRequestID

    var body: some View {
        ZStack {
            Color.black.opacity(0.05)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
        }
        .onAppear(perform: requestImage)
        .onDisappear(perform: cancelRequest)
    }

    private func requestImage() {
        cancelRequest()
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        requestID = PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 320, height: 320),
            contentMode: .aspectFill,
            options: options
        ) { requestedImage, _ in
            guard let requestedImage else { return }
            Task { @MainActor in
                image = requestedImage
            }
        }
    }

    private func cancelRequest() {
        guard requestID != PHInvalidImageRequestID else { return }
        PHImageManager.default().cancelImageRequest(requestID)
        requestID = PHInvalidImageRequestID
    }
}

private final class ChatPhotoLibraryObserver: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private var registered = false
    private var onChange: (() -> Void)?

    func start(onChange: @escaping () -> Void) {
        self.onChange = onChange
        guard !registered else { return }
        registered = true
        PHPhotoLibrary.shared().register(self)
    }

    func stop() {
        guard registered else { return }
        registered = false
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
        onChange = nil
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { [weak self] in
            self?.onChange?()
        }
    }
}

private final class ChatCameraSession: @unchecked Sendable {
    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "im.another.chat-camera-preview")
    private var configured = false

    func start() {
        queue.async { [self] in
            configureIfNeeded()
            guard configured, !session.isRunning else { return }
            session.startRunning()
        }
    }

    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if session.isRunning {
                    session.stopRunning()
                }
                continuation.resume()
            }
        }
    }

    private func configureIfNeeded() {
        guard !configured else { return }
        session.beginConfiguration()
        defer {
            session.commitConfiguration()
        }
        session.sessionPreset = .photo
        guard
            let device = AVCaptureDevice.default(
                .builtInWideAngleCamera,
                for: .video,
                position: .back
            ),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else {
            return
        }
        session.addInput(input)
        configured = true
    }
}

private struct ChatCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> ChatCameraPreviewView {
        let view = ChatCameraPreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: ChatCameraPreviewView, context: Context) {
        uiView.previewLayer.session = session
    }
}

private final class ChatCameraPreviewView: UIView {
    let previewLayer = AVCaptureVideoPreviewLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        layer.addSublayer(previewLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
    }
}

private struct ChatSystemCamera: UIViewControllerRepresentable {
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

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: ChatSystemCamera

        init(parent: ChatSystemCamera) {
            self.parent = parent
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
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
                        let data = image.jpegData(compressionQuality: 1)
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
