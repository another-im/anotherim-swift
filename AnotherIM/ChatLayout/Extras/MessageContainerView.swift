import SwiftUI

/// A container view that helps to layout the message view and its accessory
final class MessageContainerView<CustomView: MessageRow>: UIView, SwipeNotifierDelegate {
    var swipeCompletionRate: CGFloat = 0 {
        didSet {
            updateOffsets()
        }
    }

    private var customView: CustomView?

    private var hostingController: UIHostingController<CustomView>?

    // MARK: - Initialization

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupView()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupView()
    }

    // MARK: - Override

    override func layoutSubviews() {
        super.layoutSubviews()
        hostingController?.view.invalidateIntrinsicContentSize()
    }

    // MARK: - Configuration

    func configure(with view: CustomView) {
        self.customView = view

        if let hostingController {
            hostingController.rootView = view
            hostingController.view.invalidateIntrinsicContentSize()
        } else {
            hostingController = UIHostingController(rootView: view)
            guard let hostedView = hostingController?.view else { return }
            hostedView.backgroundColor = .clear

            subviews.forEach { $0.removeFromSuperview() }
            addSubview(hostedView)

            hostedView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                hostedView.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
                hostedView.bottomAnchor.constraint(equalTo: layoutMarginsGuide.bottomAnchor),
                hostedView.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
                hostedView.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor)
            ])
        }

        updateOffsets()
    }

    // MARK: - Private

    private func setupView() {
        insetsLayoutMarginsFromSafeArea = false
        layoutMargins = .zero
        clipsToBounds = false
    }

    private func updateOffsets() {
        guard let customView, let hostedView = hostingController?.view else { return }
        switch customView.message.direction {
        case .inbound:
            hostedView.transform = .identity
            hostedView.transform = CGAffineTransform(translationX: -(hostedView.frame.origin.x * swipeCompletionRate), y: 0)

        case .outbound:
            hostedView.transform = .identity
            hostedView.transform = CGAffineTransform(translationX: -(frame.origin.x * swipeCompletionRate), y: 0)
        }
    }
}
