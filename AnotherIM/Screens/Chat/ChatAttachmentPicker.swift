import AVFoundation
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// swiftlint:disable file_length

/// The composer's attachment sheet: the photo library in a grid with a live
/// camera tile, a Files picker behind the segmented control, and an optional
/// caption. Everything it hands back is a `PickedAttachment` pointing at the
/// app's own temporary copy. The composer puts what it hands back in its
/// tray (ComposerTray.swift), to go with the next Send, the field's words
/// the caption; the sheet's own caption is for other callers.
struct ChatAttachmentPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    let selectionLimit: Int
    let allowsFiles: Bool
    let allowsCaption: Bool
    let onPick: @MainActor ([PickedAttachment]) -> Void
    let onError: @MainActor (any Error) -> Void

    @State private var source = Source.media
    @State private var selection: [Selection] = []
    @State private var caption = ""
    @State private var assets: [PHAsset] = []
    @State private var showsFilePicker = false
    @State private var showsCamera = false
    @State private var isImporting = false
    @State private var inlineError: String?
    @State private var photoAuthorizationStatus = PHAuthorizationStatus.notDetermined
    @State private var cameraAuthorizationStatus = AVAuthorizationStatus.notDetermined
    @State private var cameraAvailable = false
    @State private var cameraTransitioning = false
    @State private var cameraSession: ChatCameraSession?
    @State private var assetsLoad: Task<Void, Never>?
    @State private var photoLibraryObserver = ChatPhotoLibraryObserver()

    init(
        selectionLimit: Int = 10,
        allowsFiles: Bool = true,
        allowsCaption: Bool = true,
        onPick: @escaping @MainActor ([PickedAttachment]) -> Void,
        onError: @escaping @MainActor (any Error) -> Void
    ) {
        self.selectionLimit = max(1, selectionLimit)
        self.allowsFiles = allowsFiles
        self.allowsCaption = allowsCaption
        self.onPick = onPick
        self.onError = onError
    }

    /// The binding form: what is picked is appended to `selection`, which
    /// the composer reads when the sheet closes. `existingSelectionCount`
    /// is what the composer already holds against `selectionLimit`.
    init(
        selection: Binding<[PickedAttachment]>,
        selectionLimit: Int = 10,
        existingSelectionCount: Int = 0,
        allowsFiles: Bool = true,
        allowsCaption: Bool = true,
        onError: @escaping @MainActor (any Error) -> Void
    ) {
        self.init(
            selectionLimit: max(1, selectionLimit - existingSelectionCount),
            allowsFiles: allowsFiles,
            allowsCaption: allowsCaption,
            onPick: { picked in
                selection.wrappedValue.append(contentsOf: picked)
            },
            onError: onError
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let inlineError {
                limitError(inlineError)
            }
            Divider()
            mediaGrid
            if !selection.isEmpty {
                footer
            }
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
            for item in selection {
                if case .captured(let picked) = item, let url = picked.fileURL {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            assetsLoad?.cancel()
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

    /// What the reader has ticked: a library asset by identifier, or a
    /// capture already on disk.
    enum Selection: Equatable {
        case photo(String)
        case captured(PickedAttachment)
    }

    var header: some View {
        HStack(spacing: SharedStyle.Space.x6) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(SharedStyle.Fonts.callout)
                    .frame(width: 32, height: 32)
                    .materialBackground(cornerRadius: 16)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .accessibilityLabel(String(localized: "Main.info.close", defaultValue: "Close"))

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
                    .font(SharedStyle.Fonts.callout)
            }

            Spacer()

            Color.clear
                .frame(width: 32, height: 32)
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Space.x8)
    }

    /// The caption field and the Attach button, once something is ticked.
    var footer: some View {
        VStack(spacing: SharedStyle.Space.x8) {
            Divider()
            if allowsCaption {
                TextField(
                    String(localized: "Chat.Attachments.caption", defaultValue: "Add a caption…"),
                    text: $caption,
                    axis: .vertical
                )
                .lineLimit(1 ... 3)
                .font(SharedStyle.Fonts.callout)
                .padding(.horizontal, SharedStyle.Space.x12)
                .padding(.vertical, SharedStyle.Space.x8)
                .background(
                    SharedStyle.Colors.Elements.inactive.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                )
                .padding(.horizontal, SharedStyle.Space.x16)
            }

            Button(action: commit) {
                HStack(spacing: SharedStyle.Space.x4) {
                    if isImporting {
                        ProgressView()
                            .controlSize(.small)
                            .tint(SharedStyle.Colors.Text.primaryButton)
                    } else {
                        Image(systemName: "paperclip")
                    }
                    Text(String(localized: "Chat.Attachments.attach", defaultValue: "Attach"))
                    Text("(\(selection.count))")
                }
                .font(SharedStyle.Fonts.callout.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.primaryButton)
                .frame(maxWidth: .infinity)
                .padding(.vertical, SharedStyle.Space.x12)
                .background(SharedStyle.Colors.Elements.activeFill, in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
            }
            .buttonStyle(.plain)
            .disabled(isImporting)
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.bottom, SharedStyle.Space.x8)
        }
        .background(SharedStyle.Colors.Background.light)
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
                        repeating: GridItem(.flexible(minimum: 0), spacing: SharedStyle.Space.x2),
                        count: 3
                    ),
                    spacing: SharedStyle.Space.x2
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
                .allowsHitTesting(!cameraTransitioning && !isImporting)
            }
            .scrollIndicators(.hidden)
        }
    }

    var cameraTile: some View {
        Button(action: openCamera) {
            ZStack(alignment: .topTrailing) {
                Color.black
                if let cameraSession {
                    ChatCameraPreview(previewLayer: cameraSession.previewLayer)
                        .allowsHitTesting(false)
                }
                Image(systemName: "camera.fill")
                    .font(SharedStyle.Fonts.title2)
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
                    .font(SharedStyle.Fonts.title2)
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
                    .font(SharedStyle.Fonts.title2)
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
            HStack(spacing: SharedStyle.Space.x4) {
                Image(systemName: "checkmark")
                if count > 1 {
                    Text(String(count))
                }
            }
            .font(SharedStyle.Fonts.caption.bold())
            .foregroundStyle(.white)
            .frame(minWidth: 24, minHeight: 24)
            .padding(.horizontal, count > 1 ? 5 : 0)
            .background(Capsule().fill(.black.opacity(0.65)))
            .overlay(Capsule().stroke(.white, lineWidth: 1))
            .padding(SharedStyle.Space.x6)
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
                        .font(SharedStyle.Fonts.caption2)
                        .foregroundStyle(.white)
                        .padding(SharedStyle.Space.x6)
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
                        .padding(SharedStyle.Space.x6)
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
        HStack(spacing: SharedStyle.Space.x4) {
            Image(systemName: "exclamationmark.circle.fill")
            Text(text)
                .font(SharedStyle.Fonts.subheadline)
            Spacer()
        }
        .foregroundStyle(SharedStyle.Colors.Status.red)
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Space.x8)
        .background(SharedStyle.Colors.Status.red.opacity(0.08))
    }

    var remainingSelectionCount: Int {
        max(0, selectionLimit - selection.count)
    }

    var cameraSelectionCount: Int {
        selection.reduce(into: 0) { count, item in
            guard case .captured = item else { return }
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

    /// Attach: copy the ticked assets out of the library, hand everything
    /// back with the caption on the first, and close.
    func commit() {
        guard !isImporting, !selection.isEmpty else { return }
        isImporting = true
        let items = selection
        let words = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            defer { isImporting = false }
            var picked: [PickedAttachment] = []
            do {
                for (index, item) in items.enumerated() {
                    let itemCaption = index == 0 && !words.isEmpty ? words : nil
                    switch item {
                    case .captured(let capture):
                        picked.append(Self.withCaption(capture, itemCaption))

                    case .photo(let identifier):
                        let imported = try await PhotoAttachmentImport.load(identifier)
                        do {
                            picked.append(try PickedAttachment.file(
                                imported.url,
                                name: imported.originalFilename,
                                declaredMIME: imported.mediaType,
                                caption: itemCaption,
                                temporary: true
                            ))
                        } catch {
                            imported.remove()
                            throw error
                        }
                    }
                }
            } catch {
                for item in picked where item.temporary {
                    if let url = item.fileURL { try? FileManager.default.removeItem(at: url) }
                }
                onError(error)
                return
            }
            selection.removeAll()
            onPick(picked)
            dismiss()
        }
    }

    static func withCaption(_ picked: PickedAttachment, _ caption: String?) -> PickedAttachment {
        guard let caption else { return picked }
        return PickedAttachment(
            source: picked.source,
            name: picked.name,
            mime: picked.mime,
            size: picked.size,
            caption: caption,
            voiceDurationMilliseconds: picked.voiceDurationMilliseconds,
            temporary: picked.temporary
        )
    }

    /// The camera first: it is what takes long to come up, and it no
    /// longer waits for the library to be read.
    func prepareSources() async {
        cameraAvailable = UIImagePickerController.isSourceTypeAvailable(.camera)
        if cameraAvailable {
            cameraAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
            if cameraAuthorizationStatus == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
                cameraAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
            }
            await startCameraPreviewIfNeeded()
        }

        let photoStatus = await requestPhotoAuthorization()
        photoAuthorizationStatus = photoStatus
        if photoStatus == .authorized || photoStatus == .limited {
            loadAssets()
        }
    }

    func requestPhotoAuthorization() async -> PHAuthorizationStatus {
        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard currentStatus == .notDetermined else { return currentStatus }
        return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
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

    /// Read off the main thread: walking a library of tens of thousands
    /// of items takes seconds, and on the main thread it froze the sheet,
    /// its dismissal included. A newer read replaces one still running,
    /// so a burst of library changes leaves the last one's answer.
    func loadAssets() {
        assetsLoad?.cancel()
        assetsLoad = Task { @MainActor in
            let loaded = await Task.detached(priority: .userInitiated) {
                ChatLibraryAssets(assets: Self.fetchLibraryAssets())
            }.value
            guard !Task.isCancelled else { return }
            assets = loaded.assets
        }
    }

    nonisolated static func fetchLibraryAssets() -> [PHAsset] {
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
        return loaded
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
            guard let settingsURL = UIApplication.settingsURL(pane: .camera) else { return }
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
        do {
            let picked = try PickedAttachment.file(url, temporary: true)
            selection.append(.captured(picked))
            inlineError = nil
        } catch {
            try? FileManager.default.removeItem(at: url)
            onError(error)
        }
        showsCamera = false
    }

    func cameraDismissed() {
        cameraTransitioning = false
        if cameraAuthorizationStatus == .authorized {
            cameraSession?.start()
        }
    }

    /// Files: copy each picked document into the app's temporary directory
    /// (the picker's URLs are security-scoped and short-lived). With nothing
    /// else ticked they are handed back at once, as before; otherwise they
    /// join the selection and go with Attach.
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
            var picked: [PickedAttachment] = []
            do {
                for url in selected {
                    picked.append(try Self.importDocument(url))
                }
            } catch {
                for item in picked {
                    if let url = item.fileURL { try? FileManager.default.removeItem(at: url) }
                }
                onError(error)
                return
            }
            let wasEmpty = selection.isEmpty
            selection.append(contentsOf: picked.map(Selection.captured))
            if wasEmpty, !overflowed {
                commit()
            }

        case .failure(let error):
            onError(error)
        }
    }

    static func importDocument(_ url: URL) throws -> PickedAttachment {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let fileExtension = url.pathExtension
        let copyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: false)
            .appendingPathExtension(fileExtension.isEmpty ? "bin" : fileExtension)
        var coordinatorError: NSError?
        var copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readURL in
            do {
                try FileManager.default.copyItem(at: readURL, to: copyURL)
            } catch {
                copyError = error
            }
        }
        if let coordinatorError { throw coordinatorError }
        if let copyError { throw copyError }
        let declared = UTType(filenameExtension: fileExtension)?.preferredMIMEType
        return try PickedAttachment.file(copyURL, name: url.lastPathComponent, declaredMIME: declared, temporary: true)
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

/// `PHAsset` is not `Sendable`; the array is handed over once, from the
/// detached read to the main actor, and never touched by the read again.
private struct ChatLibraryAssets: @unchecked Sendable {
    let assets: [PHAsset]
}

private final class ChatCameraSession: @unchecked Sendable {
    let session = AVCaptureSession()
    /// Bound here, while the session is idle and off the main thread:
    /// setting a preview layer's `session` waits on the session's lock,
    /// which `startRunning()` holds for as long as the camera takes to come
    /// up, and done on the main thread that kept the sheet from closing.
    let previewLayer: AVCaptureVideoPreviewLayer

    private let queue = DispatchQueue(label: "im.another.chat-camera-preview")
    private var configured = false

    init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
    }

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
        // A tile's preview: the full-resolution photo format only slowed
        // the start. The shutter is the system camera's.
        session.sessionPreset = .high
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
