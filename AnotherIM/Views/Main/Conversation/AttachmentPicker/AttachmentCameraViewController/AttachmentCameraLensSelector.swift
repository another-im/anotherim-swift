import UIKit

// TODO: change and connect to physical lenses
enum LensOption: String, CaseIterable {
    case ultraWide = "0.5"
    case wide = "1"
    case tele2x = "2"
    case tele5x = "5"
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
    private let selectedFontSize: CGFloat = 14
    
    var onLensSelected: ((LensOption) -> Void)?
    
    private var selectedLens: LensOption = .wide
    private var lensButtons: [LensOption: UIButton] = [:]
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black.withAlphaComponent(0.15)
        createButtons()
        setupConstraints()
    }

    required init?(coder: NSCoder) {
        fatalError("init with coder not implemented")
    }
    
    private func createButtons() {
        LensOption.allCases.forEach { option in
            let button = UIButton(type: .system)
            button.setTitle(option.rawValue, for: .normal)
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
                button.setTitle("\(lens.rawValue)x", for: .normal)
                button.titleLabel?.font = UIFont.systemFont(ofSize: selectedFontSize, weight: .semibold)
                button.setTitleColor(UIColor.selectedOptionCameraColor, for: .normal)
                button.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
            } else {
                button.setTitle(lens.rawValue, for: .normal)
                button.titleLabel?.font = UIFont.systemFont(ofSize: notSelectedFontSize, weight: .medium)
                button.setTitleColor(UIColor.unSelectedOptionCameraColor, for: .normal)
                button.transform = .identity
            }
        }

        onLensSelected?(option)
    }
}
