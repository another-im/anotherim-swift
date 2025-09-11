import UIKit

@MainActor
protocol AttachmentTabSelectorViewDelegate: AnyObject {
    func attachmentTabSelectorView(_ view: AttachmentTabSelectorView, didSelect attachment: MessageAttachment)
}

/// TabBar like view for selecting attachment type
final class AttachmentTabSelectorView: UIView {
    private lazy var stackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 12
        stack.distribution = .fillEqually
        
        return stack
    }()
    
    weak var delegate: AttachmentTabSelectorViewDelegate?

    private var buttons: [UIButton] = []
    private(set) var selectedAttachment: MessageAttachment = .media

    override init(frame: CGRect) {
        super.init(frame: frame)
        
        setupStackViewConstraints()
        createButtons()
        
        backgroundColor = UIColor(.Material.Background.dark)
    }

    required init?(coder: NSCoder) {
        fatalError("init with coder isn't implemented")
    }

    private func setupStackViewConstraints() {
        stackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stackView)
        
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }
    
    private func createButtons() {
        for attachment in MessageAttachment.allCases {
            let button = makeButton(for: attachment)
            buttons.append(button)
            stackView.addArrangedSubview(button)
        }
    }

    private func makeButton(for attachment: MessageAttachment) -> UIButton {
        let isSelected = selectedAttachment == attachment
        var config = UIButton.Configuration.plain()
        config.title = attachment.title
        let titleFont = UIFont.sub1
        config.attributedTitle = AttributedString(attachment.title, attributes: AttributeContainer([.font: titleFont]))
        
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.foregroundColor = isSelected ? UIColor(.Material.Text.main) : UIColor(.Material.Elements.inactive)
            return outgoing
        }
        
        let imageFont = UIFont.systemFont(ofSize: 12, weight: .light)
        let imageConfig = UIImage.SymbolConfiguration(font: imageFont)
        let imageColor = isSelected ?  UIColor(.Material.Elements.active) : UIColor(.Material.Elements.inactive)
        config.preferredSymbolConfigurationForImage = imageConfig
        config.image = UIImage(systemName: attachment.systemImage, withConfiguration: imageConfig)?.withTintColor(imageColor, renderingMode: .alwaysOriginal)
        config.imagePlacement = .top
        config.imagePadding = 2
        
        let action = UIAction { [weak self] _ in
            guard let self else { return }
            guard selectedAttachment != attachment else { return }
            selectedAttachment = attachment
            updateSelection(animated: true)
            delegate?.attachmentTabSelectorView(self, didSelect: attachment)
        }

        let button = UIButton(configuration: config, primaryAction: action)
        button.tag = attachment.hashValue
        return button
    }

    private func buttonTapped(_ sender: UIButton) {
        guard let newSelection = MessageAttachment.allCases.first(where: { $0.hashValue == sender.tag }) else { return }
        selectedAttachment = newSelection
        updateSelection(animated: true)
        delegate?.attachmentTabSelectorView(self, didSelect: newSelection)
    }

    private func updateSelection(animated: Bool) {
        for (index, attachment) in MessageAttachment.allCases.enumerated() {
            let isSelected = attachment == selectedAttachment
            let button = buttons[index]

            var config = button.configuration ?? UIButton.Configuration.plain()
            let color = isSelected ? UIColor(.Material.Text.main) : UIColor(.Material.Elements.inactive)
            let imageColor = isSelected ? UIColor(.Material.Elements.active) : UIColor(.Material.Elements.inactive)

            let titleFont = UIFont.sub1
            config.attributedTitle = AttributedString(attachment.title, attributes: AttributeContainer([.font: titleFont]))
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.foregroundColor = color
                return outgoing
            }

            let imageFont = UIFont.systemFont(ofSize: 12, weight: .light)
            let imageConfig = UIImage.SymbolConfiguration(font: imageFont)
            config.preferredSymbolConfigurationForImage = imageConfig
            config.image = UIImage(systemName: attachment.systemImage, withConfiguration: imageConfig)?
                .withTintColor(imageColor, renderingMode: .alwaysOriginal)

            if animated {
                UIView.transition(with: button, duration: 0.2, options: [.transitionCrossDissolve], animations: {
                    button.configuration = config
                })
            } else {
                button.configuration = config
            }
        }
    }

    func setSelectedAttachment(_ attachment: MessageAttachment, animated: Bool) {
        selectedAttachment = attachment
        updateSelection(animated: animated)
    }
}
