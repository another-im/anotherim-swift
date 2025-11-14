import UIKit
import Combine
import SwiftUI
import Photos

final class MediaLibraryPickerViewController: UIViewController {
    // MARK: - Media selection related Subviews
    
    private lazy var collectionView: UICollectionView = {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = collectionSpacing
        layout.minimumLineSpacing = collectionSpacing

        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = UIColor(.Material.Background.dark)
        collectionView.isScrollEnabled = true
        
        collectionView.register(MediaAssetCollectionViewCell.self, forCellWithReuseIdentifier: mediaCellIdentifier)
        collectionView.register(CameraCollectionViewCell.self, forCellWithReuseIdentifier: cameraCellIdentifier)
        
        return collectionView
    }()
    
    // MARK: - Other stored properties
    
    private let cameraCellIdentifier = "CameraCollectionViewCell"
    private let mediaCellIdentifier = "MediaAssetCollectionViewCell"
    
    private let exportService: AssetExportService
    private let fileManager: AnotherFileManager
    
    private var assets: [PHAsset] = []
    @Binding private var selectedAssets: [PHAsset]

    private let imageManager = PHCachingImageManager()
    
    private var assetCollections: [PHAssetCollection] = []
    private var selectedCollection: PHAssetCollection?
    
    private let collectionSpacing: CGFloat = 1

    private let currentUserJid: String
    
    private let maxSizeBytes: Int?
    
    /// Closure that will process fileURL from camera. It is set from outside and fileURL is processed somewhere outside of this controller. This controller just passes it to camera screen
    private let completion: () -> Void
    private let isEncrypted: Bool

    private var showsCameraCell: Bool {
        guard let selectedCollection else { return true }

        return selectedCollection.assetCollectionType == .smartAlbum && selectedCollection.assetCollectionSubtype == .smartAlbumUserLibrary
    }

    // MARK: - Init/deinit
    
    init(
        selectedAssets: Binding<[PHAsset]>,
        exportService: AssetExportService,
        fileManager: AnotherFileManager,
        currentUserJid: String,
        isEncrypted: Bool,
        maxSizeBytes: Int?,
        completion: @escaping () -> Void
    ) {
        self._selectedAssets = selectedAssets
        self.exportService = exportService
        self.fileManager = fileManager
        self.currentUserJid = currentUserJid
        self.isEncrypted = isEncrypted
        self.maxSizeBytes = maxSizeBytes
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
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
        
        setupConstraints()

        self.collectionView.alwaysBounceVertical = true
        self.collectionView.bounces = true
        
        // TODO: fix issue
        // PHPhotoLibrary.shared().register(self)

        loadAllAssets()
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
        if let collection {
            loadAssets(from: collection)
        } else {
            loadAllAssets()
        }
    }
}

// MARK: - Extension: UICollectionViewDataSource

extension MediaLibraryPickerViewController: UICollectionViewDataSource {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        let addend = showsCameraCell ? 1 : 0
        return addend + assets.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if showsCameraCell, indexPath.item == 0 {
            guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: cameraCellIdentifier, for: indexPath) as? CameraCollectionViewCell else {
                return UICollectionViewCell()
            }
            return cell
        }

        let assetIndex = showsCameraCell ? indexPath.item - 1 : indexPath.item
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: mediaCellIdentifier, for: indexPath) as? MediaAssetCollectionViewCell else {
            return UICollectionViewCell()
        }

        let asset = assets[assetIndex]
        let targetSize = CGSize(width: 200, height: 200)

        imageManager.requestImage(for: asset, targetSize: targetSize, contentMode: .aspectFill, options: nil) { image, _ in
            cell.configure(with: image)
        }
        
        let isSelected = selectedAssets.contains(asset)
        let selectedIndex = selectedAssets.firstIndex(of: asset).map { $0 + 1 }
        cell.configureSelectionIndicator(isSelected: isSelected, index: selectedIndex)

        return cell
    }
}

// MARK: - Working with assets

extension MediaLibraryPickerViewController {
    private func loadAllAssets() {
        Task.detached(priority: .userInitiated) {
            var loadedAssets: [PHAsset] = []

            let fetchOptions = PHFetchOptions()
            fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            fetchOptions.predicate = NSPredicate(
                format: "mediaType == %d || mediaType == %d",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )

            let result = PHAsset.fetchAssets(with: fetchOptions)
            result.enumerateObjects { asset, _, _ in
                loadedAssets.append(asset)
            }

            Task { @MainActor in
                self.assets = loadedAssets
                self.collectionView.reloadData()
            }
        }
    }

    private func loadAssets(from collection: PHAssetCollection) {
        Task.detached(priority: .userInitiated) {
            var loadedAssets: [PHAsset] = []
            let fetchOptions = PHFetchOptions()
            fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            fetchOptions.predicate = NSPredicate(
                format: "mediaType == %d || mediaType == %d",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )
            let result = PHAsset.fetchAssets(in: collection, options: fetchOptions)
            result.enumerateObjects { asset, _, _ in
                loadedAssets.append(asset)
            }

            Task { @MainActor in
                self.assets = loadedAssets
                self.collectionView.reloadData()
            }
        }
    }
}

// MARK: - Extension: UICollectionViewDelegate

extension MediaLibraryPickerViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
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
        guard let cell = collectionView.cellForItem(at: indexPath) as? MediaAssetCollectionViewCell else { return }
        let assetIndex = showsCameraCell ? indexPath.item - 1 : indexPath.item
        let asset = assets[assetIndex]

        if let index = selectedAssets.firstIndex(of: asset) {
            selectedAssets.remove(at: index)
        } else {
            selectedAssets.append(asset)
        }

        let indexMap: [String: Int] = Dictionary(
            uniqueKeysWithValues: selectedAssets
                .enumerated()
                .map { ($0.element.localIdentifier, $0.offset + 1) }
        )

        let selectedIndex = indexMap[asset.localIdentifier]
        let isSelected = selectedIndex != nil
        cell.configureSelectionIndicator(isSelected: isSelected, index: selectedIndex)

        for visibleCell in collectionView.visibleCells {
            guard
                let visibleIndexPath = collectionView.indexPath(for: visibleCell),
                let mediaCell = visibleCell as? MediaAssetCollectionViewCell
            else { continue }

            let visibleAssetIndex = showsCameraCell ? visibleIndexPath.item - 1 : visibleIndexPath.item
            guard assets.indices.contains(visibleAssetIndex) else { continue }

            let visibleAsset = assets[visibleAssetIndex]
            let visibleSelectedIndex = indexMap[visibleAsset.localIdentifier]
            let visibleIsSelected = visibleSelectedIndex != nil
            mediaCell.configureSelectionIndicator(isSelected: visibleIsSelected, index: visibleSelectedIndex)
        }
    }
    
    private func updateVisibleCells() {
        let indexMap: [String: Int] = Dictionary(
            uniqueKeysWithValues: selectedAssets
                .enumerated()
                .map { ($0.element.localIdentifier, $0.offset + 1) }
        )

        for cell in collectionView.visibleCells {
            guard let indexPath = collectionView.indexPath(for: cell) else { continue }

            let assetIndex = showsCameraCell ? indexPath.item - 1 : indexPath.item
            guard assets.indices.contains(assetIndex) else { continue }

            let asset = assets[assetIndex]

            guard let assetCell = cell as? MediaAssetCollectionViewCell else { continue }

            let selectedIndex = indexMap[asset.localIdentifier]
            let isSelected = selectedIndex != nil
            assetCell.configureSelectionIndicator(isSelected: isSelected, index: selectedIndex)
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if showsCameraCell, let cameraCell = cell as? CameraCollectionViewCell {
            cameraCell.startPreview()
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if showsCameraCell, let cameraCell = cell as? CameraCollectionViewCell {
            cameraCell.stopPreview()
        }
    }
}

// MARK: - Extension: UICollectionViewDelegateFlowLayout

extension MediaLibraryPickerViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let spacing: CGFloat = collectionSpacing
        let columns: CGFloat = 3
        let totalSpacing = (columns - 1) * spacing
        let itemWidth = (collectionView.bounds.width - totalSpacing) / columns
        
        return CGSize(width: itemWidth, height: itemWidth)
    }
}

// MARK: - Extension: AttachmentCameraViewControllerDelegate

extension MediaLibraryPickerViewController: AttachmentCameraViewControllerDelegate {
    func attachmentCameraViewControllerDidDismiss(_ controller: AttachmentCameraViewController) {
        let indexPath = IndexPath(item: 0, section: 0)
        guard
            showsCameraCell,
            let cell = collectionView.cellForItem(at: indexPath) as? CameraCollectionViewCell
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
            
            var shouldReload = false
            
            if let albumChanges = changeInstance.changeDetails(for: selectedCollection) {
                self.selectedCollection = albumChanges.objectAfterChanges
                shouldReload = true
            }
            
            let currentAssetsFetchResult = PHAsset.fetchAssets(in: selectedCollection, options: nil)
            if let changes = changeInstance.changeDetails(for: currentAssetsFetchResult) {
                if changes.hasIncrementalChanges {
                    self.assets = (0..<changes.fetchResultAfterChanges.count).map {
                        changes.fetchResultAfterChanges.object(at: $0)
                    }
                    
                    self.collectionView.performBatchUpdates {
                        if let removed = changes.removedIndexes, !removed.isEmpty {
                            self.collectionView.deleteItems(at: removed.map { IndexPath(item: $0, section: 0) })
                        }
                        
                        if let inserted = changes.insertedIndexes, !inserted.isEmpty {
                            self.collectionView.insertItems(at: inserted.map { IndexPath(item: $0, section: 0) })
                        }
                        
                        changes.enumerateMoves { fromIndex, toIndex in
                            self.collectionView.moveItem(
                                at: IndexPath(item: fromIndex, section: 0),
                                to: IndexPath(item: toIndex, section: 0)
                            )
                        }
                    }
                } else {
                    shouldReload = true
                }
            }
            
            if shouldReload {
                self.loadAllAssets()
            }
        }
    }
}
