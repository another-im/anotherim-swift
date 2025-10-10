import UIKit
import SwiftUI
import Combine

/// Main controller for attachments
final class AttachmentPickerViewController: UIViewController {
    // MARK: - Subview
    
    private lazy var tabSelector: AttachmentTabSelectorView = {
        let selector = AttachmentTabSelectorView(frame: .zero)
        
        return selector
    }()
    
    private lazy var sendPanelContainerView: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor(.Material.Background.dark)
        
        return view
    }()
    
    private lazy var sendButton: UIButton = {
        var configuration = UIButton.Configuration.filled()
        configuration.cornerStyle = .capsule
        configuration.title = L10n.Global.Action.send
        configuration.baseBackgroundColor = UIColor(Color.Material.Elements.active)
        
        let action = UIAction { [weak self] _ in
            self?.mediaPickerViewController.didSelectSend()
            self?.dismiss(animated: true)
        }
        
        let button = UIButton(configuration: configuration, primaryAction: action)
        
        return button
    }()
    
    private lazy var mediaPickerViewController: MediaLibraryPickerViewController = {
        let controller = MediaLibraryPickerViewController(
            exportService: exportService,
            fileManager: fileManager,
            currentUserJid: currentUserJid,
            isEncrypted: isEncrypted,
            maxSizeBytes: maxSizeBytes,
            onCaptureFinished: onCaptureFinished
        )
        return controller
    }()
    
    private lazy var filePickerViewController: FilePickerViewController = {
        let controller = FilePickerViewController(
            fileManager: fileManager,
            currentUserJid: currentUserJid,
            isEncrypted: isEncrypted,
            maxSizeBytes: maxSizeBytes,
            onFilePicked: onCaptureFinished
        )
        
        return controller
    }()
    
    private let exportService: AssetExportService
    private let fileManager: AnotherFileManager
    
    private let isEncrypted: Bool
    
    private let tabSelectorHeight: CGFloat = 36
    
    private var bottomInset: CGFloat
    private var sendPanelTopConstraint: NSLayoutConstraint?
    
    private var currentChildViewController: UIViewController?
    
    private let currentUserJid: String
    
    private let maxSizeBytes: Int?
    
    private var subscriptions = Set<AnyCancellable>()
    
    /// Closure that will process fileURL from camera. It is set from outside and fileURL is processed somewhere outside of this controller. This controller just passes it to next controller
    private let onCaptureFinished: ([FileContainerWrapper]) -> Void
    
    // MARK: - Init and lifecycle
    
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
        
        var bottomInset: CGFloat = 0
        if let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) {
            if let window = windowScene.windows.first(where: { $0.isKeyWindow }) {
                bottomInset = window.safeAreaInsets.bottom
            }
        }
        self.bottomInset = bottomInset
        
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(.Material.Background.dark)
        
        setupConstraints()
        
        tabSelector.delegate = self
        handleAttachmentTypeChange(tabSelector.selectedAttachment)
        
        createSubscriptions()
    }
    
    private func createSubscriptions() {
        createHasChosenAssetsSubscription()
    }
    
    private func createHasChosenAssetsSubscription() {
        mediaPickerViewController.hadChosenAssetsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hasChosenAssets in
                self?.handleSendPanelPosition(hasChosenAssets: hasChosenAssets)
            }
            .store(in: &subscriptions)
    }
    
    // MARK: - Constraints
    
    private func setupConstraints() {
        setupTabSelectorConstraints()
        setupSendPanelConstraints()
        setupSendButtonConstraints()
    }
    
    private func setupTabSelectorConstraints() {
        tabSelector.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tabSelector)
        
        NSLayoutConstraint.activate([
            tabSelector.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tabSelector.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabSelector.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tabSelector.heightAnchor.constraint(equalToConstant: tabSelectorHeight + bottomInset)
        ])
    }
    
    private func setupSendPanelConstraints() {
        sendPanelContainerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sendPanelContainerView)
        
        let topConstraint = sendPanelContainerView.topAnchor.constraint(equalTo: tabSelector.bottomAnchor)
        sendPanelTopConstraint = topConstraint
        NSLayoutConstraint.activate([
            topConstraint,
            sendPanelContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sendPanelContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sendPanelContainerView.heightAnchor.constraint(equalToConstant: tabSelectorHeight + bottomInset)
        ])
    }
    
    private func setupSendButtonConstraints() {
        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendPanelContainerView.addSubview(sendButton)
        
        NSLayoutConstraint.activate([
            sendButton.topAnchor.constraint(equalTo: sendPanelContainerView.topAnchor, constant: 4),
            sendButton.trailingAnchor.constraint(equalTo: sendPanelContainerView.trailingAnchor, constant: -8),
            sendButton.heightAnchor.constraint(equalToConstant: 32)
        ])
    }
    
    // MARK: - Helpers
    
    private func handleAttachmentTypeChange(_ attachmentType: MessageAttachment) {
        switch attachmentType {
        case .media:
            switchToContentController(mediaPickerViewController)
            
        case .file:
            switchToContentController(filePickerViewController)
        }
    }
    
    private func switchToContentController(_ newController: UIViewController) {
        if let current = currentChildViewController {
            current.willMove(toParent: nil)
            current.view.removeFromSuperview()
            current.removeFromParent()
        }
        
        addChild(newController)
        view.insertSubview(newController.view, belowSubview: tabSelector)
        newController.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            newController.view.topAnchor.constraint(equalTo: view.topAnchor),
            newController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            newController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            newController.view.bottomAnchor.constraint(equalTo: tabSelector.topAnchor)
        ])
        newController.didMove(toParent: self)
        
        currentChildViewController = newController
    }
    
    private func handleSendPanelPosition(hasChosenAssets: Bool) {
        if hasChosenAssets {
            sendPanelTopConstraint?.constant = -(tabSelectorHeight + bottomInset)
        } else {
            sendPanelTopConstraint?.constant = 0
        }
        
        UIView.animate(withDuration: 0.15) {
            self.view.layoutIfNeeded()
        }
    }
}
// MARK: - Extension: AttachmentTabSelectorViewDelegate

extension AttachmentPickerViewController: AttachmentTabSelectorViewDelegate {
    func attachmentTabSelectorView(_ view: AttachmentTabSelectorView, didSelect attachment: MessageAttachment) {
        handleAttachmentTypeChange(attachment)
    }
}
