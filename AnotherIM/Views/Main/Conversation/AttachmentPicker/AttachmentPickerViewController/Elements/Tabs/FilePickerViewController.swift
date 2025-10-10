import UIKit
import SwiftUICore
import another_xmpp_swift

enum FilePickerError: LocalizedError {
    case unableToSaveFile
    case fileTooLarge(maxSizeBytes: Int)
    
    var localizedDescription: String {
        switch self {
        case .unableToSaveFile:
            return L10n.Filepicker.Error.unableToCreateContainer
            
        case .fileTooLarge(let maxSizeBytes):
            return L10n.Filepicker.Error.fileTooLarge(maxSizeBytes)
        }
    }
}

final class FilePickerViewController: UIViewController {
    // MARK: - Subviews
    
    private lazy var headerView: UIView = {
        let view = UIView()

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

    private lazy var titleLabel: UILabel = {
        let label = UILabel()
        label.text = L10n.FilePicker.title
        label.font = UIFont.boldSystemFont(ofSize: 17)
        label.textAlignment = .center
        return label
    }()
    
    private lazy var buttonStackView: UIStackView = {
        let stackView = UIStackView()
        stackView.axis = .vertical
        stackView.spacing = 10
        
        return stackView
    }()
    
    private lazy var fileButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "doc.fill")
        config.imagePlacement = .leading
        config.imagePadding = 10
        config.title = L10n.FilePicker.selectFromFiles
        
        let action = UIAction { [weak self] _ in
            self?.presentDocumentPicker()
        }

        let button = UIButton(configuration: config, primaryAction: action)
        button.tintColor = UIColor(.Material.Elements.active)
        button.contentHorizontalAlignment = .leading
        return button
    }()
    
    // MARK: - Other stored properties
    
    private let fileManager: AnotherFileManager
    private let currentUserJid: String
    private let isEncrypted: Bool
    private let maxSizeBytes: Int?
    private let onFilePicked: (([FileContainerWrapper]) -> Void)
    
    // MARK: - Init and life cycle
    
    init(
        fileManager: AnotherFileManager,
        currentUserJid: String,
        isEncrypted: Bool,
        maxSizeBytes: Int?,
        onFilePicked: @escaping ([FileContainerWrapper]) -> Void
    ) {
        self.fileManager = fileManager
        self.currentUserJid = currentUserJid
        self.isEncrypted = isEncrypted
        self.maxSizeBytes = maxSizeBytes
        self.onFilePicked = onFilePicked
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        buttonStackView.addArrangedSubview(fileButton)
        
        setupConstraints()
    }
    
    // MARK: - Constraints
    
    private func setupConstraints() {
        setupHeaderConstraints()
        setupCancelButtonConstraints()
        setupTitleLabelConstraints()
        setupButtonStackConstraints()
    }
    
    private func setupHeaderConstraints() {
        headerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerView)
        
        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 44)
        ])
    }
    
    private func setupCancelButtonConstraints() {
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(closeButton)

        NSLayoutConstraint.activate([
            closeButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 16),
            closeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor)
        ])
    }

    private func setupTitleLabelConstraints() {
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            titleLabel.centerXAnchor.constraint(equalTo: headerView.centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor)
        ])
    }

    private func setupButtonStackConstraints() {
        buttonStackView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(buttonStackView)
        
        NSLayoutConstraint.activate([
            buttonStackView.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 24),
            buttonStackView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            buttonStackView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            buttonStackView.heightAnchor.constraint(equalToConstant: 50)
        ])
    }
    
    // MARK: - Helpers
    
    private func presentDocumentPicker() {
        let documentPicker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        documentPicker.allowsMultipleSelection = true
        documentPicker.delegate = self
        present(documentPicker, animated: true)
    }
    
    private func showErrorAlert(error: FilePickerError) {
        let alert = UIAlertController(title: L10n.Camera.Error.Alert.title, message: error.localizedDescription, preferredStyle: .alert)

        let action = UIAlertAction(title: L10n.Global.ok, style: .default)
        alert.addAction(action)
        
        present(alert, animated: true)
    }
}

// MARK: - Extension: UIDocumentPickerDelegate

extension FilePickerViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task {
            var containers: [FileContainerWrapper] = []
            for url in urls {
                do {
                    let wrapper = try createContainerForFile(url: url, useEncryption: isEncrypted)
                    let fileName = wrapper.container.uuid
                    let destinationURL = try await fileManager.directoryForUser(withJid: currentUserJid).appendingPathComponent(fileName)

                    try wrapper.container.file.write(to: destinationURL)
                    
                    containers.append(wrapper)
                } catch {
                    if let pickerError = error as? FilePickerError {
                        showErrorAlert(error: pickerError)
                    }
                    continue
                }
            }
            
            onFilePicked(containers)
        }
    }
    
    private func createContainerForFile(url: URL, useEncryption: Bool) throws -> FileContainerWrapper {
        let data = try Data(contentsOf: url)
        let fileExtension = url.pathExtension
        var container = FileContainer(file: data, thumbnail: nil, filetype: fileExtension)
        
        let overheadSize = Const.overheadSizeBytes
        if let maxSizeBytes {
            if data.count + overheadSize > maxSizeBytes {
                throw FilePickerError.fileTooLarge(maxSizeBytes: maxSizeBytes - overheadSize)
            }
        }
        
        var keys: FileContainer.Keys?
        if useEncryption {
            let generatedKeys = try FileContainer.generateKeys()
            keys = generatedKeys
            try container.encrypt(with: generatedKeys)
        }
        
        let wrapper = FileContainerWrapper(container: container, keys: keys)
        return wrapper
    }
}
