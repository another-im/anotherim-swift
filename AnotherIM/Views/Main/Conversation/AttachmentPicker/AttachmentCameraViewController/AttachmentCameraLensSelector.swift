import UIKit

struct LensOption: Hashable {
    let factor: CGFloat
    
    var displayName: String {
        String(format: "%.1fx", (factor / 2))
    }
    
    static func standardOptions(in range: ClosedRange<CGFloat>) -> [LensOption] {
        [0.5, 1, 2, 5]
            .filter { range.contains($0) }
            .map { LensOption(factor: $0) }
    }
}

final class AttachmentCameraLensSelector: UIView {
    private let stackView: UIStackView = {
        let stackView = UIStackView()
        stackView.axis = .horizontal
        stackView.spacing = 12
        stackView.alignment = .center
        stackView.distribution = .equalSpacing
        return stackView
    }()
    
    private let notSelectedHeight: CGFloat = 30
    
    private let notSelectedFontSize: CGFloat = 12
    private let selectedFontSize: CGFloat = 12
    
    var onLensSelected: ((LensOption) -> Void)?
    
    private(set) var selectedLens: LensOption
    private let availableLensOptions: [LensOption]
    private var lensButtons: [LensOption: UIButton] = [:]
    
    init(options: [LensOption], selected: LensOption) {
        self.availableLensOptions = options
        self.selectedLens = selected
        
        super.init(frame: .zero)
        
        backgroundColor = .black.withAlphaComponent(0.15)
        createButtons()
        setupConstraints()
        selectLens(selected)
    }

    required init?(coder: NSCoder) {
        fatalError("init with coder not implemented")
    }
    
    private func createButtons() {
        availableLensOptions.forEach { option in
            let button = UIButton(type: .system)
            button.setTitle(option.displayName, for: .normal)
            button.titleLabel?.font = UIFont.systemFont(ofSize: notSelectedFontSize, weight: .medium)
            button.setTitleColor(.white, for: .normal)
            button.backgroundColor = UIColor.black.withAlphaComponent(0.35)
            button.layer.cornerRadius = notSelectedHeight / 2
            button.clipsToBounds = true
            
            let action = UIAction { [weak self] _ in
                self?.selectLens(option)
            }
            button.addAction(action, for: .touchUpInside)
            
            lensButtons[option] = button
            
            button.translatesAutoresizingMaskIntoConstraints = false

            stackView.addArrangedSubview(button)
            
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalTo: button.heightAnchor),
                button.widthAnchor.constraint(equalToConstant: notSelectedHeight)
            ])
        }
    }
    
    private func setupConstraints() {
        stackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stackView)
        
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])
    }
    
    private func selectLens(_ option: LensOption) {
        selectedLens = option

        for (lens, button) in lensButtons {
            if lens == option {
                button.setTitle("\(lens.displayName)", for: .normal)
                button.titleLabel?.font = UIFont.systemFont(ofSize: selectedFontSize, weight: .semibold)
                button.setTitleColor(UIColor.selectedOptionCameraColor, for: .normal)
                button.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
            } else {
                button.setTitle(lens.displayName, for: .normal)
                button.titleLabel?.font = UIFont.systemFont(ofSize: notSelectedFontSize, weight: .medium)
                button.setTitleColor(UIColor.unSelectedOptionCameraColor, for: .normal)
                button.transform = .identity
            }
        }

        onLensSelected?(option)
    }
}
