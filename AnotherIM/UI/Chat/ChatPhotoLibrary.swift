import Photos
import SwiftUI
import UIKit

/// "Photo or Video…" (style guide 4в7): the library in a grid under the sheet's bar, three columns on a phone and
/// four in a wide window, the album in the bar's title with its menu (Recents first, the system's albums, then the
/// user's, empty ones left out); a ticked picture shows its number in the order ticked. With limited access a
/// strip over the grid says so and offers Manage; without access, the way to Settings. Attach copies the ticked
/// out of the library and hands them back.
struct ChatPhotoLibrary: View {
    let limit: Int
    let onPick: @MainActor ([PickedAttachment]) -> Void
    let onError: @MainActor (any Error) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var albums: [ChatPhotoAlbum] = []
    @State private var album: ChatPhotoAlbum?
    @State private var assets: [PHAsset] = []
    @State private var ticked: [String] = []
    @State private var isImporting = false
    @State private var overLimit = false
    @State private var observer = ChatPhotoLibraryObserver()

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
            .kitBar(
                leading: { KitCloseButton { dismiss() } },
                title: { albumTitle },
                trailing: { attachButton },
                strip: { strips }
            )
            .task { await start() }
            .onAppear { observer.start { reload() } }
            .onDisappear { observer.stop() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { reload() }
            }
    }

    // MARK: - Parts

    @ViewBuilder private var content: some View {
        switch status {
        case .authorized, .limited:
            if assets.isEmpty {
                KitEmptyState(title: String(localized: "Chat.library.empty", defaultValue: "No photos or videos"), systemImage: "photo.on.rectangle")
            } else {
                grid
            }

        case .notDetermined:
            ProgressView()

        default:
            KitEmptyState(
                title: String(localized: "Chat.library.noAccess", defaultValue: "No access to photos"),
                systemImage: "photo",
                message: String(localized: "Chat.library.noAccessHint", defaultValue: "Allow access to Photos in Settings to send them")
            ) {
                Button(String(localized: "DeviceLinkScan.camera.settings", defaultValue: "Open Settings")) {
                    if let url = UIApplication.settingsURL() { UIApplication.shared.open(url) }
                }
                .buttonStyle(.kitSecondary)
            }
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: SharedStyle.Space.x2), count: columns), spacing: SharedStyle.Space.x2) {
                ForEach(assets, id: \.localIdentifier) { asset in
                    tile(asset)
                }
            }
            .allowsHitTesting(!isImporting)
        }
        .scrollIndicators(.hidden)
    }

    private var columns: Int {
        sizeClass == .regular || SharedStyle.isMac ? 4 : 3
    }

    private func tile(_ asset: PHAsset) -> some View {
        let number = ticked.firstIndex(of: asset.localIdentifier).map { $0 + 1 }
        return Button { toggle(asset) } label: {
            ChatPhotoThumbnail(asset: asset)
                .overlay(alignment: .bottomTrailing) {
                    if asset.mediaType == .video {
                        ChatMediaPill(text: AttachmentFormatting.duration(milliseconds: Int64(asset.duration * 1000)))
                            .padding(SharedStyle.Space.x4)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    ChatPhotoTick(number: number)
                        .padding(SharedStyle.Space.x6)
                }
                .overlay {
                    if number != nil { Color.white.opacity(0.15) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(asset.mediaType == .video ? String(localized: "Chat.attachment.video", defaultValue: "Video") : String(localized: "Chat.attachment.photo", defaultValue: "Photo"))
        .accessibilityAddTraits(number != nil ? .isSelected : [])
    }

    /// the album and its arrow; its menu lists the albums with their counts
    @ViewBuilder private var albumTitle: some View {
        if albums.count > 1 {
            Menu {
                ForEach(albums) { item in
                    Button { choose(item) } label: {
                        Label {
                            Text(item.title)
                            Text(item.count.formatted())
                        } icon: {
                            if item.id == album?.id { Image(systemName: "checkmark") }
                        }
                    }
                }
            } label: {
                HStack(spacing: SharedStyle.Space.x4) {
                    Text(album?.title ?? ChatPhotoAlbum.recentsTitle)
                        .font(SharedStyle.Fonts.screenTitle)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(SharedStyle.Fonts.footnote.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .frame(minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(String(localized: "Chat.library.album", defaultValue: "Album"))
            .accessibilityValue(album?.title ?? ChatPhotoAlbum.recentsTitle)
        } else {
            KitBarTitle(title: album?.title ?? ChatPhotoAlbum.recentsTitle)
        }
    }

    @ViewBuilder private var attachButton: some View {
        if isImporting {
            ProgressView()
                .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
        } else if !ticked.isEmpty {
            KitBarTextButton(title: "\(String(localized: "Chat.Attachments.attach", defaultValue: "Attach")) (\(ticked.count))", isProminent: true, action: commit)
        }
    }

    @ViewBuilder private var strips: some View {
        if overLimit {
            KitStrip {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(SharedStyle.Colors.Status.red)
                    .accessibilityHidden(true)
                Text(String(localized: .chatAttachmentsErrorLimit(Int32(limit))))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        if status == .limited {
            KitStrip {
                Text(String(localized: "Chat.library.limited", defaultValue: "Only the photos you chose are shown"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Menu {
                    Button(String(localized: "Chat.library.selectMore", defaultValue: "Select More Photos…"), systemImage: "plus") { selectMore() }
                    Button(String(localized: "DeviceLinkScan.camera.settings", defaultValue: "Open Settings"), systemImage: "gear") {
                        if let url = UIApplication.settingsURL() { UIApplication.shared.open(url) }
                    }
                } label: {
                    Text(String(localized: "Chat.library.manage", defaultValue: "Manage"))
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(SharedStyle.Label.chip)
                        .background(SharedStyle.Colors.Elements.activeFill, in: Capsule())
                }
            }
        }
    }

    // MARK: - Acts

    private func start() async {
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        reload()
    }

    private func reload() {
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            assets = []
            albums = []
            return
        }
        let chosen = album?.id
        Task { @MainActor in
            let read = await Task.detached(priority: .userInitiated) { ChatPhotoAlbum.read() }.value
            albums = read
            let current = read.first { $0.id == chosen } ?? read.first
            album = current
            await load(current)
        }
    }

    private func choose(_ item: ChatPhotoAlbum) {
        album = item
        Task { await load(item) }
    }

    /// read off the main thread: a library of tens of thousands of items takes seconds
    private func load(_ item: ChatPhotoAlbum?) async {
        let id = item?.id
        let loaded = await Task.detached(priority: .userInitiated) { ChatPhotoAssets(assets: ChatPhotoAlbum.assets(in: id)) }.value
        assets = loaded.assets
    }

    private func toggle(_ asset: PHAsset) {
        if let index = ticked.firstIndex(of: asset.localIdentifier) {
            ticked.remove(at: index)
            overLimit = false
            return
        }
        guard ticked.count < limit else {
            overLimit = true
            return
        }
        ticked.append(asset.localIdentifier)
    }

    private func selectMore() {
        guard let presenter = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive })?
            .keyWindow?.rootViewController
        else { return }
        var top = presenter
        while let presented = top.presentedViewController { top = presented }
        Task { @MainActor in
            _ = await PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top)
            reload()
        }
    }

    private func commit() {
        guard !isImporting, !ticked.isEmpty else { return }
        isImporting = true
        let identifiers = ticked
        Task { @MainActor in
            defer { isImporting = false }
            var picked: [PickedAttachment] = []
            do {
                for identifier in identifiers {
                    let imported = try await PhotoAttachmentImport.load(identifier)
                    do {
                        picked.append(try PickedAttachment.file(imported.url, name: imported.originalFilename, declaredMIME: imported.mediaType, temporary: true))
                    } catch {
                        imported.remove()
                        throw error
                    }
                }
            } catch {
                for item in picked {
                    if let url = item.fileURL { try? FileManager.default.removeItem(at: url) }
                }
                onError(error)
                return
            }
            onPick(picked)
            dismiss()
        }
    }
}

/// A tile's tick: an empty ring, or the order it was ticked in on the accent.
private struct ChatPhotoTick: View {
    let number: Int?

    @ScaledMetric(relativeTo: .caption) private var side: CGFloat = 24

    var body: some View {
        ZStack {
            if let number {
                Circle().fill(SharedStyle.Colors.Elements.activeFill)
                Text(number.formatted())
                    .font(SharedStyle.Fonts.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
            } else {
                Circle().fill(.black.opacity(0.15))
            }
            Circle().strokeBorder(.white, lineWidth: 1.5)
        }
        .frame(width: side, height: side)
        .shadow(color: .black.opacity(0.2), radius: 1)
        .accessibilityHidden(true)
    }
}

/// One album of the menu: Recents, the system's, the user's.
struct ChatPhotoAlbum: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let count: Int

    static var recentsTitle: String {
        String(localized: "Chat.library.recents", defaultValue: "Recents")
    }

    private static let smart: [PHAssetCollectionSubtype] = [
        .smartAlbumFavorites, .smartAlbumVideos, .smartAlbumScreenshots, .smartAlbumSelfPortraits, .smartAlbumLivePhotos,
        .smartAlbumPanoramas, .smartAlbumBursts, .smartAlbumSlomoVideos, .smartAlbumTimelapses, .smartAlbumDepthEffect, .smartAlbumAnimated
    ]

    nonisolated static func read() -> [ChatPhotoAlbum] {
        var albums: [ChatPhotoAlbum] = []
        let all = PHAsset.fetchAssets(with: mediaOptions())
        albums.append(ChatPhotoAlbum(id: "", title: recentsTitle, count: all.count))
        let add = { (collection: PHAssetCollection) in
            let count = PHAsset.fetchAssets(in: collection, options: mediaOptions()).count
            if count > 0 {
                albums.append(ChatPhotoAlbum(id: collection.localIdentifier, title: collection.localizedTitle ?? "", count: count))
            }
        }
        for subtype in smart {
            PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil).enumerateObjects { collection, _, _ in add(collection) }
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "endDate", ascending: false)]
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).enumerateObjects { collection, _, _ in add(collection) }
        return albums
    }

    /// the newest first; `nil` or `""` for every picture and video
    nonisolated static func assets(in album: String?) -> [PHAsset] {
        let result: PHFetchResult<PHAsset>
        if let album, !album.isEmpty, let collection = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [album], options: nil).firstObject {
            result = PHAsset.fetchAssets(in: collection, options: mediaOptions())
        } else {
            result = PHAsset.fetchAssets(with: mediaOptions())
        }
        var loaded: [PHAsset] = []
        loaded.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in loaded.append(asset) }
        return loaded
    }

    nonisolated private static func mediaOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        return options
    }
}

private struct ChatPhotoAssets: @unchecked Sendable {
    let assets: [PHAsset]
}

/// A library picture at a tile's size, asked of Photos as it comes on screen and called off as it goes.
private struct ChatPhotoThumbnail: View {
    let asset: PHAsset

    @State private var image: UIImage?
    @State private var request = PHInvalidImageRequestID

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .onAppear(perform: ask)
            .onDisappear(perform: cancel)
    }

    private func ask() {
        cancel()
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        request = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 320, height: 320), contentMode: .aspectFill, options: options) { got, _ in
            guard let got else { return }
            Task { @MainActor in image = got }
        }
    }

    private func cancel() {
        guard request != PHInvalidImageRequestID else { return }
        PHImageManager.default().cancelImageRequest(request)
        request = PHInvalidImageRequestID
    }
}

/// Photos' changes, heard while the sheet is up.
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
        DispatchQueue.main.async { [weak self] in self?.onChange?() }
    }
}
