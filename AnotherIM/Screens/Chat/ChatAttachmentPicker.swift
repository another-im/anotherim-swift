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
    @Environment(\.scenePhase) private var scenePhase

    @Binding var selection: [ChatAttachmentSelection]
    let selectionLimit: Int
    let existingSelectionCount: Int
    let allowsFiles: Bool
    let onError: @MainActor (any Error) -> Void

    @State private var source = Source.media
    @State private var assets: [PHAsset] = []
    @State private var showsFilePicker = false
    @State private var showsCamera = false
    @State private var inlineError: String?
    @State private var photoAuthorizationStatus = PHAuthorizationStatus.notDetermined
    @State private var cameraAuthorizationStatus = AVAuthorizationStatus.notDetermined
    @State private var cameraAvailable = false
    @State private var cameraTransitioning = false
    @State private var cameraSession: ChatCameraSession?
    @State private var photoLibraryObserver = ChatPhotoLibraryObserver()

    var body: some View {
        VStack(spacing: 0) {
            header
            if let inlineError {
                limitError(inlineError)
            }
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
                refreshPhotoLibrary()
            }
        }
        .task {
            await prepareSources()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            refreshPhotoLibrary()
            Task { @MainActor in
                await refreshCameraAuthorization()
            }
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
                        showLimitError()
                        return
                    }
                    inlineError = nil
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
        if assets.isEmpty, !cameraAvailable, photoAuthorizationStatus != .limited {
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
                    if cameraAvailable {
                        if cameraAuthorizationStatus == .authorized {
                            cameraTile
                        } else {
                            cameraPermissionTile
                        }
                    }
                    ForEach(assets, id: \.localIdentifier) { asset in
                        mediaTile(asset)
                    }
                    if photoAuthorizationStatus == .limited {
                        limitedLibraryTile
                    }
                }
                .allowsHitTesting(!cameraTransitioning)
            }
            .scrollIndicators(.hidden)
        }
    }

    var cameraTile: some View {
        Button(action: openCamera) {
            ZStack(alignment: .topTrailing) {
                Color.black
                if let cameraSession {
                    ChatCameraPreview(session: cameraSession.session)
                        .allowsHitTesting(false)
                }
                Image(systemName: "camera.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)

                cameraSelectionBadge
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .contentShape(Rectangle())
            .clipped()
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }

    var cameraPermissionTile: some View {
        Button(action: requestCameraPermission) {
            ZStack {
                SharedStyle.Colors.Background.dark

                Image(systemName: "camera.fill")
                    .font(.title2)
                    .foregroundStyle(SharedStyle.Colors.Text.white)
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }

    var limitedLibraryTile: some View {
        Button(action: presentLimitedLibraryPicker) {
            ZStack {
                SharedStyle.Colors.Shape.separator.opacity(0.2)

                Image(systemName: "plus")
                    .font(.title2)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    var cameraSelectionBadge: some View {
        let count = cameraSelectionCount
        if count > 0 {
            HStack(spacing: 3) {
                Image(systemName: "checkmark")
                if count > 1 {
                    Text(String(count))
                }
            }
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white)
            .frame(minWidth: 24, minHeight: 24)
            .padding(.horizontal, count > 1 ? 5 : 0)
            .background(Capsule().fill(.black.opacity(0.65)))
            .overlay(Capsule().stroke(.white, lineWidth: 1))
            .padding(6)
        }
    }

    func mediaTile(_ asset: PHAsset) -> some View {
        Button {
            toggle(asset)
        } label: {
            ZStack(alignment: .topTrailing) {
                ChatPhotoThumbnail(asset: asset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .allowsHitTesting(false)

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
                        .allowsHitTesting(false)
                }

                if selectionIndex(for: asset) != nil {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(.black.opacity(0.65)))
                        .overlay(Circle().stroke(.white, lineWidth: 1))
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }

    func limitError(_ text: String) -> some View {
        HStack(spacing: SharedStyle.Spacing.small) {
            Image(systemName: "exclamationmark.circle.fill")
            Text(text)
                .font(SharedStyle.Fonts.body3)
            Spacer()
        }
        .foregroundStyle(SharedStyle.Colors.Status.red)
        .padding(.horizontal, SharedStyle.Padding.default)
        .padding(.vertical, SharedStyle.Padding.small)
        .background(SharedStyle.Colors.Status.red.opacity(0.08))
    }

    var remainingSelectionCount: Int {
        max(0, selectionLimit - existingSelectionCount - selection.count)
    }

    var cameraSelectionCount: Int {
        selection.reduce(into: 0) { count, item in
            guard case .file(_, temporary: true) = item else { return }
            count += 1
        }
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
            inlineError = nil
            return
        }
        guard remainingSelectionCount > 0 else {
            showLimitError()
            return
        }
        selection.append(.photo(asset.localIdentifier))
        inlineError = nil
    }

    func prepareSources() async {
        let photoStatus = await requestPhotoAuthorization()
        photoAuthorizationStatus = photoStatus
        if photoStatus == .authorized || photoStatus == .limited {
            loadAssets()
        }

        cameraAvailable = UIImagePickerController.isSourceTypeAvailable(.camera)
        guard cameraAvailable else { return }

        cameraAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
        if cameraAuthorizationStatus == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
            cameraAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
        }
        await startCameraPreviewIfNeeded()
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

    func refreshPhotoLibrary() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        photoAuthorizationStatus = status
        if status == .authorized || status == .limited {
            loadAssets()
        } else {
            assets = []
        }
    }

    func presentLimitedLibraryPicker() {
        guard photoAuthorizationStatus == .limited else { return }
        guard let presenter = foregroundPresenter() else { return }

        Task { @MainActor in
            _ = await PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: presenter)
            refreshPhotoLibrary()
        }
    }

    func foregroundPresenter() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard
            let root = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        else {
            return nil
        }

        var presenter = root
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        return presenter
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

    func refreshCameraAuthorization() async {
        guard cameraAvailable else { return }
        cameraAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
        await startCameraPreviewIfNeeded()
    }

    func requestCameraPermission() {
        switch cameraAuthorizationStatus {
        case .notDetermined:
            Task { @MainActor in
                _ = await AVCaptureDevice.requestAccess(for: .video)
                await refreshCameraAuthorization()
            }

        case .denied, .restricted:
            guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(settingsURL)

        case .authorized:
            openCamera()

        @unknown default:
            break
        }
    }

    func startCameraPreviewIfNeeded() async {
        guard cameraAvailable, cameraAuthorizationStatus == .authorized else { return }
        if let cameraSession {
            cameraSession.start()
            return
        }

        let session = await Task.detached(priority: .userInitiated) {
            ChatCameraSession()
        }.value
        cameraSession = session
        session.start()
    }

    func openCamera() {
        guard cameraAuthorizationStatus == .authorized, !cameraTransitioning else { return }
        guard remainingSelectionCount > 0 else {
            showLimitError()
            return
        }
        cameraTransitioning = true
        inlineError = nil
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
            showLimitError()
            showsCamera = false
            return
        }
        selection.append(.file(url, temporary: true))
        inlineError = nil
        showsCamera = false
    }

    func cameraDismissed() {
        cameraTransitioning = false
        if cameraAuthorizationStatus == .authorized {
            cameraSession?.start()
        }
    }

    func handleFileSelection(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            let availableCount = remainingSelectionCount
            let selected = Array(urls.prefix(availableCount))
            let overflowed = urls.count > availableCount
            if overflowed {
                showLimitError()
            } else {
                inlineError = nil
            }
            guard !selected.isEmpty else { return }
            selection.append(contentsOf: selected.map {
                .file($0, temporary: false)
            })
            if !overflowed {
                dismiss()
            }

        case .failure(let error):
            onError(error)
        }
    }

    func showLimitError() {
        inlineError = String(localized: .chatAttachmentsErrorLimit(Int32(selectionLimit)))
    }
}

private struct ChatPhotoThumbnail: View {
    let asset: PHAsset

    @State private var image: UIImage?
    @State private var requestID = PHInvalidImageRequestID

    var body: some View {
        Color.black.opacity(0.05)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipped()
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

    func photoLibraryDidChange(_: PHChange) {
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

    func makeUIView(context _: Context) -> ChatCameraPreviewView {
        let view = ChatCameraPreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: ChatCameraPreviewView, context _: Context) {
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
    required init?(coder _: NSCoder) {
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
