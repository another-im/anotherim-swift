import UIKit

/// Main controller for attachments
final class AttachmentPickerViewController: UIViewController {
    // MARK: - Subview
    
    private lazy var tabSelector: AttachmentTabSelectorView = {
        let selector = AttachmentTabSelectorView(frame: .zero)
        
        return selector
    }()
    
    private lazy var mediaPickerViewController: MediaLibraryPickerViewController = {
        let controller = MediaLibraryPickerViewController(conversationId: conversationId, currentUserJid: currentUserJid)
        return controller
    }()
    
    private lazy var filePickerViewController: FilePickerViewController = {
        let controller = FilePickerViewController()
        
        return controller
    }()
    
    private var currentChildViewController: UIViewController?
    
    private let conversationId: String
    private let currentUserJid: String
    
    // MARK: - Init and lifecycle
    
    init(conversationId: String, currentUserJid: String) {
        self.conversationId = conversationId
        self.currentUserJid = currentUserJid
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
    }
    
    // MARK: - Constraints
    
    private func setupConstraints() {
        setupTabSelectorConstraints()
    }
    
    private func setupTabSelectorConstraints() {
        tabSelector.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tabSelector)
        
        NSLayoutConstraint.activate([
            tabSelector.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tabSelector.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabSelector.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            tabSelector.heightAnchor.constraint(equalToConstant: 36)
        ])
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
    
    private func handleAttachmentTypeChange(_ attachmentType: MessageAttachment) {
        switch attachmentType {
        case .media:
            switchToContentController(mediaPickerViewController)
            
        case .file:
            switchToContentController(filePickerViewController)
        }
    }
}
// MARK: - Extension: AttachmentTabSelectorViewDelegate

extension AttachmentPickerViewController: AttachmentTabSelectorViewDelegate {
    func attachmentTabSelectorView(_ view: AttachmentTabSelectorView, didSelect attachment: MessageAttachment) {
        handleAttachmentTypeChange(attachment)
    }
}
