import UIKit
import Photos

final class MediaAssetCollectionViewCell: UICollectionViewCell {
    private let selectionIndicator = UIView()
    private let selectionLabel = UILabel()

    private let imageView = UIImageView()

    var imageRequestIdentifier: PHImageRequestID?

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true

        selectionIndicator.layer.cornerRadius = 12
        selectionIndicator.layer.borderWidth = 2
        selectionIndicator.layer.borderColor = UIColor.white.cgColor
        selectionIndicator.backgroundColor = .clear

        selectionLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        selectionLabel.textColor = .white
        selectionLabel.textAlignment = .center

        setupConstraints()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()

        imageRequestIdentifier = nil
        configure(with: nil)
        configureSelectionIndicator(isSelected: false, index: nil)
    }

    // MARK: - Constraints

    private func setupConstraints() {
        setupImageViewConstraints()
        setupSelectionIndicatorConstraints()
        setupSelectionLabelConstraints()
    }

    private func setupImageViewConstraints() {
        imageView.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])
    }

    private func setupSelectionIndicatorConstraints() {
        selectionIndicator.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(selectionIndicator)

        NSLayoutConstraint.activate([
            selectionIndicator.widthAnchor.constraint(equalToConstant: 24),
            selectionIndicator.heightAnchor.constraint(equalToConstant: 24),
            selectionIndicator.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            selectionIndicator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6)
        ])
    }

    private func setupSelectionLabelConstraints() {
        selectionLabel.translatesAutoresizingMaskIntoConstraints = false

        selectionIndicator.addSubview(selectionLabel)

        NSLayoutConstraint.activate([
            selectionLabel.centerXAnchor.constraint(equalTo: selectionIndicator.centerXAnchor),
            selectionLabel.centerYAnchor.constraint(equalTo: selectionIndicator.centerYAnchor)
        ])
    }

    // MARK: - Public

    func configure(with image: UIImage?) {
        imageView.image = image
    }

    func configureSelectionIndicator(isSelected: Bool, index: Int?) {
        if isSelected, let index = index {
            selectionIndicator.backgroundColor = .systemBlue
            selectionLabel.text = "\(index)"
            selectionLabel.isHidden = false
        } else {
            selectionIndicator.backgroundColor = .clear
            selectionLabel.text = nil
            selectionLabel.isHidden = true
        }
    }
}
