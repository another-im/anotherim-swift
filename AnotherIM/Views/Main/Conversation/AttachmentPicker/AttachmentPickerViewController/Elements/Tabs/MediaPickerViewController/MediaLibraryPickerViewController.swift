import UIKit
import Combine
import SwiftUI
import Photos

final class MediaLibraryPickerViewController: UIViewController {
    // MARK: - Subviews
    
    // MARK: - Header subviews
    
    private lazy var headerView: UIView = {
        let view = UIView()
        view.backgroundColor = .clear

        return view
    }()

    private lazy var closeButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "xmark")
        config.baseForegroundColor = UIColor(Color.Material.Elements.active)
        let action = UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        }
        
        let button = UIButton(configuration: config, primaryAction: action)
        return button
    }()

    private lazy var albumButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.title = L10n.MediaPicker.recents
        config.attributedTitle = AttributedString(L10n.MediaPicker.recents, attributes: AttributeContainer([
            .font: UIFont.systemFont(ofSize: 17, weight: .semibold)
        ]))
        config.image = UIImage(systemName: "chevron.down")
        config.imagePlacement = .trailing
        config.imagePadding = 6
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        config.baseForegroundColor = UIColor(Color.Material.Text.main)

        let button = UIButton(configuration: config)
        button.showsMenuAsPrimaryAction = true
        button.menu = UIMenu(title: "", children: [])
        return button
    }()
    
    // MARK: - Camera Roll access subviews

    private lazy var accessStatusView: UIView = {
        let view = UIView()
        view.backgroundColor = .clear
        
        return view
    }()

    private lazy var accessLabel: UILabel = {
        let label = UILabel()
        label.text = L10n.MediaPicker.Access.limited
        label.textAlignment = .left
        label.numberOfLines = 0
        label.font = .systemFont(ofSize: 14)
        return label
    }()

    private lazy var manageButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        config.title = L10n.Global.Action.manage
        config.baseBackgroundColor = UIColor(Color.Material.Elements.active)

        let action = UIAction { [weak self] _ in
            let alert = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)

            let selectMorePhotosAction = UIAlertAction(title: L10n.MediaPicker.ManageSheet.selectMorePhotos, style: .default) { [weak self] _ in
                guard let self else { return}
                PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: self) { [weak self] assetIds in
                    print("limited picker completion, \(assetIds)")
                    
                    guard let self else { return }
                    let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: assetIds, options: nil)

                    var newAssets: [PHAsset] = []
                    fetchResult.enumerateObjects { asset, _, _ in
                        newAssets.append(asset)
                    }
                    DispatchQueue.main.async {
                        self.assets.append(contentsOf: newAssets)
                        self.collectionView.reloadData()
                    }
                }
            }
            
            alert.addAction(selectMorePhotosAction)
            
            let changeSettingsAction = UIAlertAction(title: L10n.MediaPicker.ManageSheet.changeSettings, style: .default) { _ in
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    if UIApplication.shared.canOpenURL(url) {
                        UIApplication.shared.open(url, options: [:], completionHandler: nil)
                    }
                }
            }
            alert.addAction(changeSettingsAction)
            
            let cancelAction = UIAlertAction(title: L10n.Global.cancel, style: .cancel)
            alert.addAction(cancelAction)
            
            self?.present(alert, animated: true)
        }
        
        let button = UIButton(configuration: config, primaryAction: action)
        return button
    }()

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
    private var selectedAssets: [PHAsset] = [] {
        willSet {
            let hasAssets = !newValue.isEmpty
            hadChosenAssetsSubject.send(hasAssets)
        }
    }
    private let hadChosenAssetsSubject = PassthroughSubject<Bool, Never>()
    var hadChosenAssetsPublisher: AnyPublisher<Bool, Never> {
        return hadChosenAssetsSubject.eraseToAnyPublisher()
    }
    private let imageManager = PHCachingImageManager()
    
    private var assetCollections: [PHAssetCollection] = []
    private var selectedCollection: PHAssetCollection?
    
    private let collectionSpacing: CGFloat = 1
    
    private var accessStatusHeightConstraint: NSLayoutConstraint?

    private let currentUserJid: String
    
    private let maxSizeBytes: Int?
    
    /// Closure that will process fileURL from camera. It is set from outside and fileURL is processed somewhere outside of this controller. This controller just passes it to camera screen
    private let onCaptureFinished: ([FileContainerWrapper]) -> Void
    private let isEncrypted: Bool
    
    // MARK: - Init/deinit
    
    init(
        exportService: AssetExportService,
        fileManager: AnotherFileManager,
        currentUserJid: String,
        isEncrypted: Bool,
        maxSizeBytes: Int?,
        onCaptureFinished: @escaping ([FileContainerWrapper]) -> Void
    ) {
        self.exportService = exportService
        self.fileManager = fileManager
        self.currentUserJid = currentUserJid
        self.isEncrypted = isEncrypted
        self.maxSizeBytes = maxSizeBytes
        self.onCaptureFinished = onCaptureFinished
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
        
        checkPhotoLibraryPermission()
    }
    
    private func setupConstraints() {
        setupHeaderViewConstraints()
        setupCloseButtonConstraints()
        setupAlbumButtonConstraints()
        setupAccessStatusViewConstraints()
        setupManageButtonConstraints()
        setupAccessLabelConstraints()
        setupCollectionViewConstraints()
    }
    
    private func setupHeaderViewConstraints() {
        headerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerView)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 44)
        ])
    }
    
    private func setupCloseButtonConstraints() {
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(closeButton)
        
        NSLayoutConstraint.activate([
            closeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            closeButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 16)
        ])
    }
    
    private func setupAlbumButtonConstraints() {
        albumButton.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(albumButton)
        
        NSLayoutConstraint.activate([
            albumButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            albumButton.centerXAnchor.constraint(equalTo: headerView.centerXAnchor)
        ])
    }

    private func setupAccessStatusViewConstraints() {
        accessStatusView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(accessStatusView)
        
        let heightConstraint = accessStatusView.heightAnchor.constraint(equalToConstant: 88)
        accessStatusHeightConstraint = heightConstraint

        NSLayoutConstraint.activate([
            accessStatusView.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 8),
            accessStatusView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            accessStatusView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            heightConstraint
        ])
    }

    private func setupAccessLabelConstraints() {
        accessLabel.translatesAutoresizingMaskIntoConstraints = false
        accessStatusView.addSubview(accessLabel)

        accessLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        accessLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        NSLayoutConstraint.activate([
            accessLabel.topAnchor.constraint(equalTo: accessStatusView.topAnchor, constant: 8),
            accessLabel.leadingAnchor.constraint(equalTo: accessStatusView.leadingAnchor, constant: 8),
            accessLabel.bottomAnchor.constraint(equalTo: accessStatusView.bottomAnchor, constant: -8),
            accessLabel.trailingAnchor.constraint(lessThanOrEqualTo: manageButton.leadingAnchor, constant: -8)
        ])
    }
    
    private func setupManageButtonConstraints() {
        manageButton.translatesAutoresizingMaskIntoConstraints = false
        accessStatusView.addSubview(manageButton)

        manageButton.setContentHuggingPriority(.required, for: .horizontal)
        manageButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        NSLayoutConstraint.activate([
            manageButton.trailingAnchor.constraint(equalTo: accessStatusView.trailingAnchor, constant: -8),
            manageButton.centerYAnchor.constraint(equalTo: accessStatusView.centerYAnchor)
        ])
    }
    
    private func setupCollectionViewConstraints() {
        collectionView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: accessStatusView.bottomAnchor, constant: 8),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }
    
    // MARK: - Helpers
    
    private func applyAttributedTitle(
        to button: UIButton,
        title: String,
        font: UIFont,
        color: UIColor
    ) {
        var config = button.configuration ?? UIButton.Configuration.plain()

        let attributed = AttributedString(title, attributes: AttributeContainer([
            .font: font,
            .foregroundColor: color
        ]))

        config.attributedTitle = attributed
        button.configuration = config
    }
}

// MARK: - Extension: UICollectionViewDataSource

extension MediaLibraryPickerViewController: UICollectionViewDataSource {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        let addend = selectedCollection == nil ? 1 : 0
        return addend + assets.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if selectedCollection == nil, indexPath.item == 0 {
            guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: cameraCellIdentifier, for: indexPath) as? CameraCollectionViewCell else {
                return UICollectionViewCell()
            }
            return cell
        }

        let assetIndex = selectedCollection == nil ? indexPath.item - 1 : indexPath.item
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
    func didSelectSend() {
        Task {
            guard let url = try? await fileManager.directoryForUser(withJid: currentUserJid) else {
                return
            }
            
            await exportService.exportAssets(selectedAssets, to: url, useEncryption: isEncrypted, attachmentTargetSizeBytes: maxSizeBytes)
        }
    }
    
    private func checkPhotoLibraryPermission() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized:
            accessStatusView.isHidden = true
            accessStatusHeightConstraint?.constant = 0
            fetchInitialAssets()
            
        case .limited:
            accessStatusView.isHidden = false
            accessStatusHeightConstraint?.constant = 88
            fetchInitialAssets()
            
        case .notDetermined:
            Task {
                let newStatus = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                if newStatus == .authorized {
                    accessStatusView.isHidden = true
                    accessStatusHeightConstraint?.constant = 0
                    fetchInitialAssets()
                } else if newStatus == .limited {
                    fetchInitialAssets()
                }
            }
            
        default:
            break
        }
    }
    
    private func loadAllAssets() {
        assets.removeAll()

        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)

        let result = PHAsset.fetchAssets(with: fetchOptions)
        result.enumerateObjects { asset, _, _ in
            self.assets.append(asset)
        }

        collectionView.reloadData()
    }

    private func loadAssets(from collection: PHAssetCollection) {
        DispatchQueue.global(qos: .userInitiated).async {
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

            DispatchQueue.main.async {
                self.assets = loadedAssets
                self.collectionView.reloadData()
            }
        }
    }
    
    private func fetchInitialAssets() {
        fetchAssetCollections()
        selectedCollection = nil
        applyAttributedTitle(
            to: albumButton,
            title: L10n.MediaPicker.recents,
            font: .systemFont(ofSize: 17, weight: .semibold),
            color: UIColor(Color.Material.Text.main)
        )
        loadAllAssets()
        updateAlbumMenu()
    }
    
    private func fetchAssetCollections() {
        var collections: [PHAssetCollection] = []

        let smartAlbums = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .albumRegular, options: nil)
        smartAlbums.enumerateObjects { collection, _, _ in
            collections.append(collection)
        }

        let userAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        userAlbums.enumerateObjects { collection, _, _ in
            collections.append(collection)
        }

        self.assetCollections = collections.filter { collection in
            let assets = PHAsset.fetchAssets(in: collection, options: nil)
            // swiftlint:disable empty_count
            return assets.count > 0
            // swiftlint:enable empty_count
        }
    }
    
    private func updateAlbumMenu() {
        var actions: [UIAction] = []

        let recentsAction = UIAction(title: L10n.MediaPicker.recents) { [weak self] _ in
            guard let self else { return }
            selectedCollection = nil
            applyAttributedTitle(
                to: albumButton,
                title: L10n.MediaPicker.recents,
                font: .systemFont(ofSize: 17, weight: .semibold),
                color: UIColor(Color.Material.Text.main)
            )
            loadAllAssets()
        }
        actions.append(recentsAction)

        let albumActions = assetCollections.map { collection in
            UIAction(title: collection.localizedTitle ?? "Album") { [weak self] _ in
                guard let self else { return }
                selectedCollection = collection
                applyAttributedTitle(
                    to: albumButton,
                    title: collection.localizedTitle  ?? "Album",
                    font: .systemFont(ofSize: 17, weight: .semibold),
                    color: UIColor(Color.Material.Text.main)
                )
                loadAssets(from: collection)
            }
        }
        actions.append(contentsOf: albumActions)

        albumButton.menu = UIMenu(title: "", options: .displayInline, children: actions)
    }
}

// MARK: - Extension: UICollectionViewDelegate

extension MediaLibraryPickerViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if selectedCollection == nil, indexPath == IndexPath(item: 0, section: 0) {
            showCameraScreen(indexPath: indexPath)
        } else {
            toggleAsset(at: indexPath)
        }
    }
    
    private func showCameraScreen(indexPath: IndexPath) {
        // swiftlint:disable indentation_width
        guard let cell = collectionView.cellForItem(at: indexPath) as? CameraCollectionViewCell,
              let context = cell.makePresentationContext() else {
            return
        }
        // swiftlint:enable indentation_width
        
        let cameraViewController = AttachmentCameraViewController(
            fileManager: fileManager,
            context: context,
            currentUserJid: currentUserJid,
            isEncrypted: isEncrypted,
            maxSizeBytes: maxSizeBytes,
            onCaptureFinished: onCaptureFinished
        )
        cameraViewController.delegate = self
        cameraViewController.modalPresentationStyle = .overFullScreen
        cameraViewController.modalTransitionStyle = .crossDissolve
        present(cameraViewController, animated: true)
    }
    
    private func toggleAsset(at indexPath: IndexPath) {
        guard let cell = collectionView.cellForItem(at: indexPath) as? MediaAssetCollectionViewCell else {
            return
        }
        let assetIndex = selectedCollection == nil ? indexPath.item - 1 : indexPath.item
        let asset = assets[assetIndex]
        
        if let index = selectedAssets.firstIndex(of: asset) {
            selectedAssets.remove(at: index)
        } else {
            selectedAssets.append(asset)
        }
        
        let isSelected = selectedAssets.contains(asset)
        let selectedIndex = isSelected ? selectedAssets.firstIndex(of: asset).map { selectedAssets.distance(from: selectedAssets.startIndex, to: $0) + 1 } : nil
        cell.configureSelectionIndicator(isSelected: isSelected, index: selectedIndex)
        
        updateVisibleCells()
    }
    
    private func updateVisibleCells() {
        for cell in collectionView.visibleCells {
            guard let indexPath = collectionView.indexPath(for: cell) else { continue }

            let assetIndex = selectedCollection == nil ? indexPath.item - 1 : indexPath.item
            guard assets.indices.contains(assetIndex) else { continue }

            let asset = assets[assetIndex]

            if let assetCell = cell as? MediaAssetCollectionViewCell {
                let isSelected = selectedAssets.contains(asset)
                let selectedIndex = selectedAssets.firstIndex(of: asset).map { $0 + 1 }
                assetCell.configureSelectionIndicator(isSelected: isSelected, index: selectedIndex)
            }
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if selectedCollection == nil, let cameraCell = cell as? CameraCollectionViewCell {
            cameraCell.startPreview()
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if selectedCollection == nil, let cameraCell = cell as? CameraCollectionViewCell {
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
        // swiftlint:disable indentation_width
        guard selectedCollection == nil,
              let cell = collectionView.cellForItem(at: indexPath) as? CameraCollectionViewCell else {
            return
        }
        // swiftlint:enable indentation_width
        
        cell.setPreviewLayer(controller.previewLayer)
    }
}

// MARK: - PHPhotoLibraryChangeObserver

extension MediaLibraryPickerViewController: @preconcurrency PHPhotoLibraryChangeObserver {
    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async {
            guard let selectedCollection = self.selectedCollection else {
                self.fetchInitialAssets()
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
                self.fetchInitialAssets()
            }
        }
    }
}
