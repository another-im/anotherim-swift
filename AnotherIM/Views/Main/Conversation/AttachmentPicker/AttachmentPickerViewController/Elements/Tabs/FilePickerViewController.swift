import UIKit
import SwiftUI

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
    
    private let onFilePicked: ((AttachmentURLType) -> Void)
    
    // MARK: - Init and life cycle
    
    init(onFilePicked: @escaping (AttachmentURLType) -> Void) {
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
    
    private func presentDocumentPicker() {
        let documentPicker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        documentPicker.allowsMultipleSelection = true
        documentPicker.delegate = self
        present(documentPicker, animated: true)
    }
}

// MARK: - Extension: UIDocumentPickerDelegate

extension FilePickerViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        onFilePicked(.file(urls: urls))
    }
}
