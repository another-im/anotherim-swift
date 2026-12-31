import Photos
import SwiftUI
import UIKit

/// The paperclip's Photo or Video: the photo library in a grid, and an
/// optional caption. Everything it hands back is a `PickedAttachment`
/// pointing at the app's own temporary copy. The composer puts what it
/// hands back in its tray (ComposerTray.swift), to go with the next Send,
/// the field's words the caption; the sheet's own caption is for other
/// callers. the camera and files are in the paperclip's menu (ChatAttachMenu.swift)
struct ChatAttachmentPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    let selectionLimit: Int
    let allowsCaption: Bool
    let onPick: @MainActor ([PickedAttachment]) -> Void
    let onError: @MainActor (any Error) -> Void

    @State private var selection: [String] = []
    @State private var caption = ""
    @State private var assets: [PHAsset] = []
    @State private var isImporting = false
    @State private var inlineError: String?
    @State private var photoAuthorizationStatus = PHAuthorizationStatus.notDetermined
    @State private var assetsLoad: Task<Void, Never>?
    @State private var libraryRead = false
    @State private var albums: [ChatPhotoAlbum] = []
    @State private var albumCovers: [String: UIImage] = [:]
    /// nil is recents
    @State private var album: String?
    @State private var photoLibraryObserver = ChatPhotoLibraryObserver()

    init(
        selectionLimit: Int = 10,
        allowsCaption: Bool = true,
        onPick: @escaping @MainActor ([PickedAttachment]) -> Void,
        onError: @escaping @MainActor (any Error) -> Void
    ) {
        self.selectionLimit = max(1, selectionLimit)
        self.allowsCaption = allowsCaption
        self.onPick = onPick
        self.onError = onError
    }

    /// The binding form: what is picked is appended to `selection`, which
    /// the composer reads when the sheet closes.
    init(
        selection: Binding<[PickedAttachment]>,
        selectionLimit: Int = 10,
        allowsCaption: Bool = true,
        onError: @escaping @MainActor (any Error) -> Void
    ) {
        self.init(
            selectionLimit: selectionLimit,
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
            if photoAuthorizationStatus == .limited {
                limitedBanner
            }
            if let inlineError {
                limitError(inlineError)
            }
            Divider()
            mediaGrid
            if !selection.isEmpty {
                footer
            }
        }
        .onAppear {
            photoLibraryObserver.start {
                refreshPhotoLibrary()
            }
        }
        .task {
            await prepareLibrary()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            refreshPhotoLibrary()
        }
        .onDisappear {
            photoLibraryObserver.stop()
            assetsLoad?.cancel()
        }
    }
}

private extension ChatAttachmentPicker {
    var header: some View {
        HStack(spacing: SharedStyle.Space.x6) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(SharedStyle.Fonts.callout)
                    .frame(width: 32, height: 32)
                    .materialBackground(cornerRadius: SharedStyle.Radius.x16, shadow: .raised)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(String(localized: "Main.info.close", defaultValue: "Close"))

            Spacer()

            albumMenu

            Spacer()

            Color.clear
                .frame(width: 44, height: 44)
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
                    in: RoundedRectangle(cornerRadius: SharedStyle.Radius.x16)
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
                .background(SharedStyle.Colors.Elements.activeFill, in: RoundedRectangle(cornerRadius: SharedStyle.Radius.x12))
            }
            .buttonStyle(.plain)
            .disabled(isImporting)
            .keyboardShortcut(.defaultAction)
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.bottom, SharedStyle.Space.x8)
        }
        .background(SharedStyle.Colors.Background.light)
    }

    @ViewBuilder
    var mediaGrid: some View {
        if assets.isEmpty, photoAuthorizationStatus == .denied || photoAuthorizationStatus == .restricted {
            ContentUnavailableView {
                SwiftUI.Label("No Media Access", systemImage: "photo")
            } actions: {
                Button(String(localized: "DeviceLinkScan.camera.settings", defaultValue: "Open Settings")) {
                    if let url = UIApplication.settingsURL(pane: .photos) {
                        UIApplication.shared.open(url)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if assets.isEmpty, libraryRead, photoAuthorizationStatus == .authorized {
            ContentUnavailableView(
                String(localized: "Chat.Attachments.libraryEmpty", defaultValue: "No photos or videos"),
                systemImage: "photo"
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(minimum: 0), spacing: SharedStyle.Space.x2),
                        count: Self.columns
                    ),
                    spacing: SharedStyle.Space.x2
                ) {
                    ForEach(assets, id: \.localIdentifier) { asset in
                        mediaTile(asset)
                    }
                }
                .allowsHitTesting(!isImporting)
            }
            .scrollIndicators(.hidden)
        }
    }

    /// the mac's and ipad's sheet is wider
    static var columns: Int {
        UIDevice.current.userInterfaceIdiom == .phone ? 3 : 4
    }

    var albumTitle: String {
        albums.first { $0.id == album }?.title ?? String(localized: "Chat.Attachments.recents", defaultValue: "Recents")
    }

    /// telegram's album switch: the title opens the albums, each with its count and cover
    @ViewBuilder
    var albumMenu: some View {
        let title = Text(albumTitle)
            .font(SharedStyle.Fonts.screenTitle)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .lineLimit(1)
        if albums.count > 1 {
            HStack(spacing: SharedStyle.Space.x4) {
                title
                Image(systemName: "chevron.down")
                    .font(SharedStyle.Fonts.caption.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            .accessibilityHidden(true)
            // uikit's menu: swiftui's drops a picture that is not a symbol
            .overlay {
                ChatAlbumMenuButton(albums: albums, covers: albumCovers, title: albumTitle, onSelect: select)
            }
        } else {
            title
        }
    }

    /// in telegram's place for it: over the grid, where a long allowed list cannot hide it
    var limitedBanner: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            Text(String(localized: "Chat.Attachments.limited", defaultValue: "Only the photos you chose are shown"))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            Spacer(minLength: 0)
            Menu {
                Button(
                    String(localized: "Chat.Attachments.limited.more", defaultValue: "Select More Photos…"),
                    systemImage: "photo.badge.plus",
                    action: presentLimitedLibraryPicker
                )
                Button(
                    String(localized: "DeviceLinkScan.camera.settings", defaultValue: "Open Settings"),
                    systemImage: "gear"
                ) {
                    if let url = UIApplication.settingsURL(pane: .photos) {
                        UIApplication.shared.open(url)
                    }
                }
            } label: {
                Text(String(localized: "Chat.Attachments.limited.manage", defaultValue: "Manage"))
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.primaryButton)
                    .padding(SharedStyle.Label.chip)
                    .background(SharedStyle.Colors.Elements.activeFill, in: Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Space.x8)
    }

    func select(_ id: String?) {
        guard id != album else { return }
        album = id
        libraryRead = false
        assets = []
        loadAssets()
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
                        .shadow(.overMedia)
                        .frame(
                            maxWidth: .infinity,
                            maxHeight: .infinity,
                            alignment: .bottomTrailing
                        )
                        .allowsHitTesting(false)
                }

                if selection.contains(asset.localIdentifier) {
                    Image(systemName: "checkmark")
                        .font(SharedStyle.Fonts.shapeGlyph(12, weight: .bold))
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

    func toggle(_ asset: PHAsset) {
        if let index = selection.firstIndex(of: asset.localIdentifier) {
            selection.remove(at: index)
            inlineError = nil
            return
        }
        guard selection.count < selectionLimit else {
            inlineError = String(localized: .chatAttachmentsErrorLimit(Int32(selectionLimit)))
            return
        }
        selection.append(asset.localIdentifier)
        inlineError = nil
    }

    /// Attach: copy the ticked assets out of the library, hand them back
    /// with the caption on the first, and close.
    func commit() {
        guard !isImporting, !selection.isEmpty else { return }
        isImporting = true
        let identifiers = selection
        let words = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            defer { isImporting = false }
            var picked: [PickedAttachment] = []
            do {
                for (index, identifier) in identifiers.enumerated() {
                    let imported = try await PhotoAttachmentImport.load(identifier)
                    do {
                        picked.append(try PickedAttachment.file(
                            imported.url,
                            name: imported.originalFilename,
                            declaredMIME: imported.mediaType,
                            caption: index == 0 && !words.isEmpty ? words : nil,
                            temporary: true
                        ))
                    } catch {
                        imported.remove()
                        throw error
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

    func prepareLibrary() async {
        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let status = currentStatus == .notDetermined
            ? await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            : currentStatus
        photoAuthorizationStatus = status
        if status == .authorized || status == .limited {
            loadAssets()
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

    /// Read off the main thread: walking a library of tens of thousands
    /// of items takes seconds, and on the main thread it froze the sheet,
    /// its dismissal included. A newer read replaces one still running,
    /// so a burst of library changes leaves the last one's answer.
    func loadAssets() {
        assetsLoad?.cancel()
        let album = album
        assetsLoad = Task { @MainActor in
            let loaded = await Task.detached(priority: .userInitiated) {
                (ChatLibraryAssets(assets: Self.fetchLibraryAssets(album: album)), ChatPhotoAlbums(albums: ChatPhotoAlbum.fetchAll(options: Self.mediaOptions)))
            }.value
            guard !Task.isCancelled else { return }
            assets = loaded.0.assets
            albums = loaded.1.albums
            libraryRead = true
            if album != nil, !albums.contains(where: { $0.id == album }) {
                select(nil)
            }
            loadAlbumCovers()
        }
    }

    func loadAlbumCovers() {
        for item in albums {
            guard let cover = item.cover, albumCovers[item.id ?? ""] == nil else { continue }
            ChatPhotoAlbum.requestCover(cover) { image in
                albumCovers[item.id ?? ""] = image
            }
        }
    }

    nonisolated static var mediaOptions: PHFetchOptions {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        return options
    }

    nonisolated static func fetchLibraryAssets(album: String?) -> [PHAsset] {
        let result: PHFetchResult<PHAsset>
        if
            let album,
            let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [album], options: nil).firstObject
        {
            result = PHAsset.fetchAssets(in: collection, options: mediaOptions)
        } else {
            result = PHAsset.fetchAssets(with: mediaOptions)
        }
        var loaded: [PHAsset] = []
        loaded.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            loaded.append(asset)
        }
        return loaded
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

private struct ChatAlbumMenuButton: UIViewRepresentable {
    let albums: [ChatPhotoAlbum]
    let covers: [String: UIImage]
    let title: String
    let onSelect: @MainActor (String?) -> Void

    func makeUIView(context _: Context) -> UIButton {
        let button = UIButton(type: .custom)
        button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        return button
    }

    func updateUIView(_ button: UIButton, context _: Context) {
        button.accessibilityLabel = title
        button.menu = UIMenu(children: albums.map { album in
            UIAction(title: album.title, subtitle: album.count.formatted(), image: covers[album.id ?? ""]) { _ in
                onSelect(album.id)
            }
        })
    }
}

/// one line of the album menu; `id` nil is recents, the whole library
private struct ChatPhotoAlbum: Identifiable {
    let id: String?
    let title: String
    let count: Int
    let cover: PHAsset?

    /// telegram's choice and order: recents, favorites, the kinds, then the user's albums, the newest first; none empty
    static func fetchAll(options: PHFetchOptions) -> [ChatPhotoAlbum] {
        let kinds: [PHAssetCollectionSubtype] = [
            .smartAlbumVideos,
            .smartAlbumScreenshots,
            .smartAlbumSelfPortraits,
            .smartAlbumLivePhotos,
            .smartAlbumPanoramas,
            .smartAlbumBursts,
            .smartAlbumSlomoVideos,
            .smartAlbumTimelapses,
            .smartAlbumDepthEffect,
            .smartAlbumAnimated
        ]
        var collections: [PHAssetCollection] = []
        let smart = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil)
        smart.enumerateObjects { collection, _, _ in
            if collection.assetCollectionSubtype == .smartAlbumFavorites { collections.append(collection) }
        }
        smart.enumerateObjects { collection, _, _ in
            if kinds.contains(collection.assetCollectionSubtype) { collections.append(collection) }
        }
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
            .enumerateObjects(options: .reverse) { collection, _, _ in
                collections.append(collection)
            }

        let library = PHAsset.fetchAssets(with: options)
        var albums = [ChatPhotoAlbum(
            id: nil,
            title: String(localized: "Chat.Attachments.recents", defaultValue: "Recents"),
            count: library.count,
            cover: library.firstObject
        )]
        for collection in collections {
            let result = PHAsset.fetchAssets(in: collection, options: options)
            guard let cover = result.firstObject else { continue }
            albums.append(ChatPhotoAlbum(
                id: collection.localIdentifier,
                title: collection.localizedTitle ?? "",
                count: result.count,
                cover: cover
            ))
        }
        return albums
    }

    /// telegram's 24, drawn as it is: a menu tints a template
    @MainActor
    static func requestCover(_ asset: PHAsset, then: @escaping @MainActor (UIImage) -> Void) {
        let side: CGFloat = 24
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: side * 3, height: side * 3),
            contentMode: .aspectFill,
            options: options
        ) { image, _ in
            guard let image else { return }
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            let cover = UIGraphicsImageRenderer(size: rect.size).image { _ in
                UIBezierPath(roundedRect: rect, cornerRadius: SharedStyle.Radius.x8).addClip()
                let scale = max(side / image.size.width, side / image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
            }
            .withRenderingMode(.alwaysOriginal)
            Task { @MainActor in then(cover) }
        }
    }
}

private struct ChatPhotoAlbums: @unchecked Sendable {
    let albums: [ChatPhotoAlbum]
}
