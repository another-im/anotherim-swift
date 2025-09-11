import UIKit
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
        config.title = L10n.Global.close
        let action = UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        }
        
        let button = UIButton(configuration: config, primaryAction: action)
        return button
    }()

    private lazy var albumButton: UIButton = {
        let button = UIButton(type: .system)
        button.setTitle(L10n.MediaPicker.recents, for: .normal)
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
        label.numberOfLines = 0
        label.font = .systemFont(ofSize: 12)
        return label
    }()

    private lazy var manageButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.title = L10n.Global.Action.manage
        
        let action = UIAction { [weak self] _ in
            let alert = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
            alert.addAction(UIAlertAction(title: L10n.MediaPicker.ManageSheet.selectMorePhotos, style: .default))
            alert.addAction(UIAlertAction(title: L10n.MediaPicker.ManageSheet.changeSettings, style: .default))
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
    
    private var assets: [PHAsset] = []
    private let imageManager = PHCachingImageManager()
    
    private var assetCollections: [PHAssetCollection] = []
    private var selectedCollection: PHAssetCollection?
    
    private let collectionSpacing: CGFloat = 1
    
    // MARK: - VC lifecycle and constraints

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(.Material.Background.dark)
        
        collectionView.dataSource = self
        collectionView.delegate = self
        
        accessStatusView.backgroundColor = .red
        accessStatusView.isHidden = true
        setupConstraints()

        self.collectionView.alwaysBounceVertical = true
        self.collectionView.bounces = true
        
        checkPhotoLibraryPermission()
    }
    
    private func setupConstraints() {
        setupHeaderViewConstraints()
        setupCloseButtonConstraints()
        setupAlbumButtonConstraints()
        setupAccessStatusViewConstraints()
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
        // TODO: fix manageButton
        accessStatusView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(accessStatusView)
//        manageButton.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            accessStatusView.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 8),
            accessStatusView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            accessStatusView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            accessStatusView.heightAnchor.constraint(equalToConstant: 88)
//
//            manageButton.leadingAnchor.constraint(equalTo: accessLabel.trailingAnchor, constant: 8),
//            manageButton.trailingAnchor.constraint(equalTo: accessStatusView.trailingAnchor, constant: -8),
//            manageButton.centerYAnchor.constraint(equalTo: accessLabel.centerYAnchor)
        ])
    }

    private func setupAccessLabelConstraints() {
        accessLabel.translatesAutoresizingMaskIntoConstraints = false
        accessStatusView.addSubview(accessLabel)
        
        NSLayoutConstraint.activate([
            accessLabel.topAnchor.constraint(equalTo: accessStatusView.topAnchor, constant: 8),
            accessLabel.leadingAnchor.constraint(equalTo: accessStatusView.leadingAnchor, constant: 8),
            accessLabel.bottomAnchor.constraint(equalTo: accessStatusView.bottomAnchor, constant: -8)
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

    private func checkPhotoLibraryPermission() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized, .limited:
            fetchInitialAssets()
            
        case .notDetermined:
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
                if newStatus == .authorized || newStatus == .limited {
                    DispatchQueue.main.async {
                        self.fetchInitialAssets()
                    }
                }
            }
            
        default:
            // TODO: show placeholder / error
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
        albumButton.setTitle(L10n.MediaPicker.recents, for: .normal)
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
            self?.selectedCollection = nil
            self?.albumButton.setTitle(L10n.MediaPicker.recents, for: .normal)
            self?.loadAllAssets()
        }
        actions.append(recentsAction)

        let albumActions = assetCollections.map { collection in
            UIAction(title: collection.localizedTitle ?? "Album") { [weak self] _ in
                self?.selectedCollection = collection
                self?.albumButton.setTitle(collection.localizedTitle ?? "Album", for: .normal)
                self?.loadAssets(from: collection)
            }
        }
        actions.append(contentsOf: albumActions)

        albumButton.menu = UIMenu(title: "", options: .displayInline, children: actions)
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

        return cell
    }
}

// MARK: - Extension: UICollectionViewDelegate

extension MediaLibraryPickerViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if selectedCollection == nil, indexPath == IndexPath(item: 0, section: 0) {
            // swiftlint:disable indentation_width
            guard let cell = collectionView.cellForItem(at: indexPath) as? CameraCollectionViewCell,
                  let context = cell.makePresentationContext() else {
                return
            }
            // swiftlint:enable indentation_width
            
            let cameraViewController = AttachmentCameraViewController(context: context)
            cameraViewController.delegate = self
            cameraViewController.modalPresentationStyle = .overFullScreen
            cameraViewController.modalTransitionStyle = .crossDissolve
            present(cameraViewController, animated: true)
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
