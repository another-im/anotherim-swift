import Combine
import Photos
import SwiftUI
import UIKit

final class MediaLibraryPickerViewController: UIViewController {
    // MARK: - Media selection related Subviews

    private lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = collectionViewItemSpacing
        layout.minimumLineSpacing = collectionViewItemSpacing

        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = UIColor(.Material.Background.dark)
        collectionView.isScrollEnabled = true

        collectionView.register(
            MediaAssetCollectionViewCell.self,
            forCellWithReuseIdentifier: mediaCellReuseIdentifier
        )
        collectionView.register(
            CameraCollectionViewCell.self,
            forCellWithReuseIdentifier: cameraCellReuseIdentifier
        )

        return collectionView
    }()

    // MARK: - Other stored properties

    private let cameraCellReuseIdentifier = "CameraCollectionViewCell"
    private let mediaCellReuseIdentifier = "MediaAssetCollectionViewCell"

    private let fileManager: AnotherFileManager

    private var assetsFetchResult: PHFetchResult<PHAsset>?
    private var selectedAssetIdentifiers: Set<String> = []

    @Binding private var selectedAssets: [PHAsset]

    private let imageManager = PHCachingImageManager()

    private var assetCollections: [PHAssetCollection] = []
    private var selectedCollection: PHAssetCollection?

    private let collectionViewItemSpacing: CGFloat = 1
    private let collectionViewColumnsCount: CGFloat = 3

    private let currentUserJid: String
    private let maxSizeBytes: Int?

    private let completion: () -> Void
    private let isEncrypted: Bool

    private lazy var imageRequestOptions: PHImageRequestOptions = {
        let requestOptions = PHImageRequestOptions()
        requestOptions.isSynchronous = false
        requestOptions.deliveryMode = .opportunistic
        requestOptions.resizeMode = .fast
        requestOptions.isNetworkAccessAllowed = false
        return requestOptions
    }()

    private var showsCameraCell: Bool {
        guard let selectedCollection else { return true }
        return selectedCollection.assetCollectionType == .smartAlbum
            && selectedCollection.assetCollectionSubtype == .smartAlbumUserLibrary
    }

    // MARK: - Init/deinit

    init(
        selectedAssets: Binding<[PHAsset]>,
        fileManager: AnotherFileManager,
        currentUserJid: String,
        isEncrypted: Bool,
        maxSizeBytes: Int?,
        completion: @escaping () -> Void
    ) {
        _selectedAssets = selectedAssets
        self.fileManager = fileManager
        self.currentUserJid = currentUserJid
        self.isEncrypted = isEncrypted
        self.maxSizeBytes = maxSizeBytes
        self.completion = completion
        super.init(nibName: nil, bundle: nil)

        selectedAssetIdentifiers = Set(selectedAssets.wrappedValue.map(\.localIdentifier))
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - VC lifecycle and constraints

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(.Material.Background.dark)

        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.prefetchDataSource = self

        setupConstraints()

        collectionView.alwaysBounceVertical = true
        collectionView.bounces = true

        // TODO: fix issue
        // PHPhotoLibrary.shared().register(self)

        loadAssetsForCurrentSelection()
    }

    private func setupConstraints() {
        view.addSubview(collectionView)

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    func updateSelectedCollection(_ collection: PHAssetCollection?) {
        guard selectedCollection != collection else { return }
        selectedCollection = collection

        imageManager.stopCachingImagesForAllAssets()
        loadAssetsForCurrentSelection()
    }
}

// MARK: - UICollectionViewDataSource

extension MediaLibraryPickerViewController: UICollectionViewDataSource {
    func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int {
        let cameraCellAddend = showsCameraCell ? 1 : 0
        return cameraCellAddend + (assetsFetchResult?.count ?? 0)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        if showsCameraCell, indexPath.item == 0 {
            guard
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: cameraCellReuseIdentifier,
                    for: indexPath
                ) as? CameraCollectionViewCell
            else {
                return UICollectionViewCell()
            }
            return cell
        }

        guard
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: mediaCellReuseIdentifier,
                for: indexPath
            ) as? MediaAssetCollectionViewCell,
            let asset = asset(for: indexPath)
        else {
            return UICollectionViewCell()
        }

        if let existingRequestIdentifier = cell.imageRequestIdentifier {
            imageManager.cancelImageRequest(existingRequestIdentifier)
        }

        let targetSize = thumbnailTargetSize(for: collectionView)

        let newRequestIdentifier = imageManager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: imageRequestOptions
        ) { image, _ in
            cell.configure(with: image)
        }

        cell.imageRequestIdentifier = newRequestIdentifier

        let assetIdentifier = asset.localIdentifier
        let isSelected = selectedAssetIdentifiers.contains(assetIdentifier)
        let selectedIndex = selectedIndexForAssetIdentifier(assetIdentifier)

        cell.configureSelectionIndicator(isSelected: isSelected, index: selectedIndex)

        return cell
    }
}

// MARK: - Asset loading

extension MediaLibraryPickerViewController {
    private func loadAssetsForCurrentSelection() {
        if let selectedCollection {
            loadAssets(from: selectedCollection)
        } else {
            loadAllAssets()
        }
    }

    private func loadAllAssets() {
        Task.detached(priority: .userInitiated) {
            let fetchOptions = PHFetchOptions()
            fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            fetchOptions.predicate = NSPredicate(
                format: "mediaType == %d || mediaType == %d",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )

            let fetchResult = PHAsset.fetchAssets(with: fetchOptions)

            await MainActor.run {
                self.assetsFetchResult = fetchResult
                self.collectionView.reloadData()
            }
        }
    }

    private func loadAssets(from collection: PHAssetCollection) {
        Task.detached(priority: .userInitiated) {
            let fetchOptions = PHFetchOptions()
            fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            fetchOptions.predicate = NSPredicate(
                format: "mediaType == %d || mediaType == %d",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )

            let fetchResult = PHAsset.fetchAssets(in: collection, options: fetchOptions)

            await MainActor.run {
                self.assetsFetchResult = fetchResult
                self.collectionView.reloadData()
            }
        }
    }

    private func asset(for indexPath: IndexPath) -> PHAsset? {
        guard let assetsFetchResult else { return nil }

        let assetIndexInFetchResult: Int
        if showsCameraCell {
            assetIndexInFetchResult = indexPath.item - 1
        } else {
            assetIndexInFetchResult = indexPath.item
        }

        guard assetIndexInFetchResult >= 0, assetIndexInFetchResult < assetsFetchResult.count else {
            return nil
        }

        return assetsFetchResult.object(at: assetIndexInFetchResult)
    }

    private func thumbnailTargetSize(for collectionView: UICollectionView) -> CGSize {
        let itemWidth = itemWidthForCollectionView(collectionView)
        let screenScale = UIScreen.main.scale
        return CGSize(width: itemWidth * screenScale, height: itemWidth * screenScale)
    }

    private func itemWidthForCollectionView(_ collectionView: UICollectionView) -> CGFloat {
        let totalInterItemSpacing = (collectionViewColumnsCount - 1) * collectionViewItemSpacing
        return (collectionView.bounds.width - totalInterItemSpacing) / collectionViewColumnsCount
    }

    private func selectedIndexForAssetIdentifier(_ assetIdentifier: String) -> Int? {
        guard selectedAssetIdentifiers.contains(assetIdentifier) else { return nil }
        return selectedAssets.firstIndex(where: { $0.localIdentifier == assetIdentifier }).map { $0 + 1 }
    }
}

// MARK: - UICollectionViewDelegate

extension MediaLibraryPickerViewController: UICollectionViewDelegate {
    func collectionView(_: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if showsCameraCell, indexPath == IndexPath(item: 0, section: 0) {
            showCameraScreen(indexPath: indexPath)
        } else {
            toggleAsset(at: indexPath)
        }
    }

    private func showCameraScreen(indexPath: IndexPath) {
        guard
            let cell = collectionView.cellForItem(at: indexPath) as? CameraCollectionViewCell,
            let context = cell.makePresentationContext()
        else {
            return
        }

        let cameraViewController = AttachmentCameraViewController(
            fileManager: fileManager,
            context: context,
            currentUserJid: currentUserJid,
            isEncrypted: isEncrypted,
            maxSizeBytes: maxSizeBytes,
            completion: completion
        )
        cameraViewController.delegate = self
        cameraViewController.modalPresentationStyle = .overFullScreen
        cameraViewController.modalTransitionStyle = .crossDissolve
        present(cameraViewController, animated: true)
    }

    private func toggleAsset(at indexPath: IndexPath) {
        guard
            let asset = asset(for: indexPath)
        else {
            return
        }

        let assetIdentifier = asset.localIdentifier

        if let existingIndex = selectedAssets.firstIndex(where: { $0.localIdentifier == assetIdentifier }) {
            selectedAssets.remove(at: existingIndex)
            selectedAssetIdentifiers.remove(assetIdentifier)
        } else {
            selectedAssets.append(asset)
            selectedAssetIdentifiers.insert(assetIdentifier)
        }

        updateVisibleCellsSelectionIndicators()
    }

    private func updateVisibleCellsSelectionIndicators() {
        let selectedIndexMap: [String: Int] = Dictionary(
            uniqueKeysWithValues: selectedAssets.enumerated().map { selectedOffset, selectedAsset in
                (selectedAsset.localIdentifier, selectedOffset + 1)
            }
        )

        for visibleCell in collectionView.visibleCells {
            guard
                let visibleIndexPath = collectionView.indexPath(for: visibleCell)
            else {
                continue
            }

            if showsCameraCell, visibleIndexPath.item == 0 {
                continue
            }

            guard
                let asset = asset(for: visibleIndexPath),
                let mediaCell = visibleCell as? MediaAssetCollectionViewCell
            else {
                continue
            }

            let assetIdentifier = asset.localIdentifier
            let selectedIndex = selectedIndexMap[assetIdentifier]
            let isSelected = selectedIndex != nil
            mediaCell.configureSelectionIndicator(isSelected: isSelected, index: selectedIndex)
        }
    }

    func collectionView(_: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt _: IndexPath) {
        if showsCameraCell, let cameraCell = cell as? CameraCollectionViewCell {
            cameraCell.startPreview()
        }
    }

    func collectionView(_: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt _: IndexPath) {
        if showsCameraCell, let cameraCell = cell as? CameraCollectionViewCell {
            cameraCell.stopPreview()
        }

        if
            let mediaCell = cell as? MediaAssetCollectionViewCell,
            let existingRequestIdentifier = mediaCell.imageRequestIdentifier {
            imageManager.cancelImageRequest(existingRequestIdentifier)
            mediaCell.imageRequestIdentifier = nil
        }
    }
}

// MARK: - UICollectionViewDelegateFlowLayout

extension MediaLibraryPickerViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(
        _ collectionView: UICollectionView,
        layout _: UICollectionViewLayout,
        sizeForItemAt _: IndexPath
    ) -> CGSize {
        let itemWidth = itemWidthForCollectionView(collectionView)
        return CGSize(width: itemWidth, height: itemWidth)
    }
}

// MARK: - UICollectionViewDataSourcePrefetching (caching)

extension MediaLibraryPickerViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let targetSize = thumbnailTargetSize(for: collectionView)
        let assetsToCache = indexPaths.compactMap { asset(for: $0) }

        guard !assetsToCache.isEmpty else { return }

        imageManager.startCachingImages(
            for: assetsToCache,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: imageRequestOptions
        )
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        let targetSize = thumbnailTargetSize(for: collectionView)
        let assetsToStopCaching = indexPaths.compactMap { asset(for: $0) }

        guard !assetsToStopCaching.isEmpty else { return }

        imageManager.stopCachingImages(
            for: assetsToStopCaching,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: imageRequestOptions
        )
    }
}

// MARK: - AttachmentCameraViewControllerDelegate

extension MediaLibraryPickerViewController: AttachmentCameraViewControllerDelegate {
    func attachmentCameraViewControllerDidDismiss(_ controller: AttachmentCameraViewController) {
        let cameraIndexPath = IndexPath(item: 0, section: 0)

        guard
            showsCameraCell,
            let cell = collectionView.cellForItem(at: cameraIndexPath) as? CameraCollectionViewCell
        else {
            return
        }

        cell.setPreviewLayer(controller.previewLayer)
    }
}

// MARK: - PHPhotoLibraryChangeObserver

extension MediaLibraryPickerViewController: @preconcurrency PHPhotoLibraryChangeObserver {
    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async {
            guard let selectedCollection = self.selectedCollection else {
                self.loadAllAssets()
                return
            }

            var shouldReloadAll = false

            if let albumChanges = changeInstance.changeDetails(for: selectedCollection) {
                self.selectedCollection = albumChanges.objectAfterChanges
                shouldReloadAll = true
            }

            guard let assetsFetchResult = self.assetsFetchResult else {
                self.loadAssets(from: selectedCollection)
                return
            }

            if let changes = changeInstance.changeDetails(for: assetsFetchResult) {
                if changes.hasIncrementalChanges {
                    self.assetsFetchResult = changes.fetchResultAfterChanges

                    self.collectionView.performBatchUpdates {
                        if let removedIndexes = changes.removedIndexes, !removedIndexes.isEmpty {
                            self.collectionView.deleteItems(at: removedIndexes.map { removedIndex in
                                IndexPath(item: self.showsCameraCell ? removedIndex + 1 : removedIndex, section: 0)
                            })
                        }

                        if let insertedIndexes = changes.insertedIndexes, !insertedIndexes.isEmpty {
                            self.collectionView.insertItems(at: insertedIndexes.map { insertedIndex in
                                IndexPath(item: self.showsCameraCell ? insertedIndex + 1 : insertedIndex, section: 0)
                            })
                        }

                        changes.enumerateMoves { fromIndex, toIndex in
                            self.collectionView.moveItem(
                                at: IndexPath(item: self.showsCameraCell ? fromIndex + 1 : fromIndex, section: 0),
                                to: IndexPath(item: self.showsCameraCell ? toIndex + 1 : toIndex, section: 0)
                            )
                        }
                    }
                } else {
                    shouldReloadAll = true
                }
            }

            if shouldReloadAll {
                self.loadAssets(from: selectedCollection)
            }
        }
    }
}
