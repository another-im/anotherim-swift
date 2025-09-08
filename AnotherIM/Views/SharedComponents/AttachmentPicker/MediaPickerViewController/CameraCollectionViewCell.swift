import UIKit
@preconcurrency import AVFoundation

final class CameraCollectionViewCell: UICollectionViewCell {
    private let placeholderView = UIVisualEffectView(effect: UIBlurEffect(style: .extraLight))
    
    private let previewView = UIView()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var captureSession: AVCaptureSession?

    // MARK: - Init and life cycle
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        setupPlaceholderViewConstraints()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer?.frame = previewView.bounds
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        captureSession?.stopRunning()
        captureSession = nil
        previewLayer?.removeFromSuperlayer()
        previewLayer = nil
    }
    
    private func setupPlaceholderViewConstraints() {
        placeholderView.translatesAutoresizingMaskIntoConstraints = false
        
        contentView.addSubview(placeholderView)
        
        NSLayoutConstraint.activate([
            placeholderView.topAnchor.constraint(equalTo: contentView.topAnchor),
            placeholderView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            placeholderView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            placeholderView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])
    }
    
    // MARK: - Helpers

    private func setupPreview() {
        previewView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(previewView)

        NSLayoutConstraint.activate([
            previewView.topAnchor.constraint(equalTo: contentView.topAnchor),
            previewView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            previewView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            previewView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        ])

        previewView.isUserInteractionEnabled = false
        
        let session = AVCaptureSession()
        session.beginConfiguration()
        session.sessionPreset = .medium

        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else {
            // TODO: handle error
            return
        }

        session.addInput(input)
        session.commitConfiguration()

        let previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.needsDisplayOnBoundsChange = true

        previewView.layer.addSublayer(previewLayer)
        self.previewView.layoutIfNeeded()
        previewLayer.frame = self.previewView.bounds
        
        self.previewLayer = previewLayer
        self.captureSession = session
        
        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }

    func startPreview() {
        guard let session = captureSession else {
            setupPreview()
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }

    func stopPreview() {
        guard let session = captureSession else { return }
        
        DispatchQueue.global(qos: .userInitiated).async {
            session.stopRunning()
        }
    }
}
