import UIKit
@preconcurrency import AVFoundation

@MainActor
protocol AttachmentCameraViewControllerDelegate: AnyObject {
    func attachmentCameraViewControllerDidDismiss(_ controller: AttachmentCameraViewController)
}

enum CaptureMode: CaseIterable {
    case video
    case photo
    
    var title: String {
        switch self {
        case .video:
            return L10n.Camera.CaptureMode.video
            
        case .photo:
            return L10n.Camera.CaptureMode.photo
        }
    }
}

final class AttachmentCameraViewController: UIViewController {
    // MARK: - Subviews
    
    private lazy var topOverlayView: UIView = {
        let view = UIView()
        view.backgroundColor = .clear
        
        return view
    }()
    
    private lazy var previewContainerView: UIView = {
        let view = UIView()
        
        return view
    }()
    
    private lazy var lensSelector: AttachmentCameraLensSelector = {
        let view = AttachmentCameraLensSelector()
        view.onLensSelected = { [weak self] selectedLens in
            self?.handleLensChange(selectedLens)
        }
        
        return view
    }()
    
    private lazy var bottomOverlayView: UIView = {
        let view = UIView()
        view.backgroundColor = .clear
        
        return view
    }()
    
    private lazy var closeButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = buttonBackgroundColor
        config.cornerStyle = .capsule
        config.buttonSize = .medium
        let image = UIImage(systemName: "xmark")?.withConfiguration(UIImage.SymbolConfiguration(pointSize: 14, weight: .bold))
        config.image = image
        config.imagePadding = 0
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)

        let action = UIAction { [weak self] _ in
            guard let self else { return }
            self.previewLayer.opacity = 0
            self.dismiss(animated: true) {
                self.delegate?.attachmentCameraViewControllerDidDismiss(self)
            }
        }
        
        let button = UIButton(configuration: config, primaryAction: action)

        return button
    }()
    
    private lazy var captureModeSegmentedControl: UISegmentedControl = {
        let segments = CaptureMode.allCases.map(\.title)
        
        let control = UISegmentedControl(items: segments)
        
        let action = UIAction { [weak self] _ in
            guard let self else { return }
            guard !self.isCapturing else { return }
            
            let index = control.selectedSegmentIndex
            guard let selectedMode = CaptureMode.allCases[safe: index] else { return }

            guard self.currentCaptureMode != selectedMode else { return }

            self.currentCaptureMode = selectedMode
            self.configureCaptureSession(for: selectedMode)
        }
        
        control.addAction(action, for: .valueChanged)
        control.selectedSegmentIndex = 1
        control.backgroundColor = .clear
        control.selectedSegmentTintColor = .clear
        control.setTitleTextAttributes([.foregroundColor: UIColor.selectedOptionCameraColor], for: .selected)
        control.setTitleTextAttributes([.foregroundColor: UIColor.unSelectedOptionCameraColor], for: .normal)
        return control
    }()
    
    private lazy var shutterButton: UIButton = {
        let button = UIButton(type: .custom)

        let action = UIAction { [weak self] _ in
            guard let self else { return }
            
            UIView.animate(
                withDuration: 0.1,
                animations: {
                    self.shutterButton.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
                    self.shutterButton.layer.borderColor = UIColor.lightGray.cgColor
                    if let innerCircle = self.shutterButton.subviews.first {
                        innerCircle.backgroundColor = UIColor(white: 0.9, alpha: 1.0)
                    }
                },
                completion: { _ in
                    UIView.animate(withDuration: 0.1) {
                        self.shutterButton.transform = .identity
                        self.shutterButton.layer.borderColor = UIColor.white.cgColor
                        if let innerCircle = self.shutterButton.subviews.first {
                            innerCircle.backgroundColor = .white
                        }
                    }
                })
            
            handleCapture()
        }
        
        button.addAction(action, for: .touchUpInside)

        button.backgroundColor = .clear
        button.layer.cornerRadius = shutterButtonWidth / 2
        button.layer.borderWidth = 4
        button.layer.borderColor = UIColor.white.cgColor
        button.clipsToBounds = true
        
        return button
    }()
    
    // MARK: - Other stored properties
    
    weak var delegate: AttachmentCameraViewControllerDelegate?
    
    let previewLayer: AVCaptureVideoPreviewLayer
    private let captureSession: AVCaptureSession
    private var currentCaptureMode: CaptureMode = .photo
    private var isCapturing: Bool = false
    
    private let buttonBackgroundColor = UIColor(red: 33/255, green: 33/255, blue: 33/255, alpha: 1)
    
    private let lensSelectorHeight: CGFloat = 44
    private let shutterButtonWidth: CGFloat = 80
    
    // MARK: - Init

    init(context: CameraPresentationContext) {
        context.previewLayer.removeFromSuperlayer()
        self.captureSession = context.session
        self.previewLayer = context.previewLayer
        
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - VC lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.backgroundColor = .black
        
        setupConstraints()
        
        lensSelector.layer.cornerRadius = lensSelectorHeight / 2
        
        configureCaptureSession(for: currentCaptureMode)
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer.frame = previewContainerView.bounds
    }
    
    // MARK: - Constraints
    
    private func setupConstraints() {
        setupTopOverlayConstraints()
        setupPreviewConstraints()
        setupBottomOverlayConstraints()
        setupCloseButtonConstraints()
        setupCaptureModeSegmentedControlConstraints()
        setupShutterButtonConstraints()
        setupLensSelectorConstraints()
    }
    
    private func setupTopOverlayConstraints() {
        topOverlayView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topOverlayView)
        
        NSLayoutConstraint.activate([
            topOverlayView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            topOverlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topOverlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topOverlayView.heightAnchor.constraint(equalToConstant: 80)
        ])
    }
    
    private func setupPreviewConstraints() {
        previewContainerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(previewContainerView)

        NSLayoutConstraint.activate([
            previewContainerView.topAnchor.constraint(equalTo: topOverlayView.bottomAnchor),
            previewContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            previewContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        previewContainerView.layer.addSublayer(previewLayer)
    }
    
    private func setupBottomOverlayConstraints() {
        bottomOverlayView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomOverlayView)
        
        NSLayoutConstraint.activate([
            bottomOverlayView.topAnchor.constraint(equalTo: previewContainerView.bottomAnchor),
            bottomOverlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomOverlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomOverlayView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            bottomOverlayView.heightAnchor.constraint(equalToConstant: 180)
        ])
    }
    
    private func setupCloseButtonConstraints() {
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        bottomOverlayView.addSubview(closeButton)

        NSLayoutConstraint.activate([
            closeButton.leadingAnchor.constraint(equalTo: bottomOverlayView.leadingAnchor, constant: 16),
            closeButton.centerYAnchor.constraint(equalTo: bottomOverlayView.centerYAnchor)
        ])
    }
    
    private func setupCaptureModeSegmentedControlConstraints() {
        captureModeSegmentedControl.translatesAutoresizingMaskIntoConstraints = false
        bottomOverlayView.addSubview(captureModeSegmentedControl)

        NSLayoutConstraint.activate([
            captureModeSegmentedControl.centerXAnchor.constraint(equalTo: bottomOverlayView.centerXAnchor),
            captureModeSegmentedControl.topAnchor.constraint(equalTo: bottomOverlayView.topAnchor, constant: 16)
        ])
    }
    
    private func setupShutterButtonConstraints() {
        shutterButton.translatesAutoresizingMaskIntoConstraints = false
        bottomOverlayView.addSubview(shutterButton)
        
        let innerCircle = UIView()
        innerCircle.translatesAutoresizingMaskIntoConstraints = false
        innerCircle.backgroundColor = .white
        innerCircle.layer.cornerRadius = 32
        innerCircle.isUserInteractionEnabled = false

        shutterButton.addSubview(innerCircle)

        NSLayoutConstraint.activate([
            innerCircle.centerXAnchor.constraint(equalTo: shutterButton.centerXAnchor),
            innerCircle.centerYAnchor.constraint(equalTo: shutterButton.centerYAnchor),
            innerCircle.widthAnchor.constraint(equalToConstant: 64),
            innerCircle.heightAnchor.constraint(equalToConstant: 64)
        ])

        NSLayoutConstraint.activate([
            shutterButton.centerXAnchor.constraint(equalTo: bottomOverlayView.centerXAnchor),
            shutterButton.bottomAnchor.constraint(equalTo: bottomOverlayView.safeAreaLayoutGuide.bottomAnchor, constant: -24),
            shutterButton.widthAnchor.constraint(equalToConstant: shutterButtonWidth),
            shutterButton.heightAnchor.constraint(equalToConstant: shutterButtonWidth)
        ])
    }
    
    private func setupLensSelectorConstraints() {
        lensSelector.translatesAutoresizingMaskIntoConstraints = false
        previewContainerView.addSubview(lensSelector)

        NSLayoutConstraint.activate([
            lensSelector.bottomAnchor.constraint(equalTo: previewContainerView.bottomAnchor, constant: -24),
            lensSelector.centerXAnchor.constraint(equalTo: previewContainerView.centerXAnchor),
            lensSelector.heightAnchor.constraint(equalToConstant: lensSelectorHeight)
        ])
    }
    
    // MARK: - Camera related
    
    private func configureCaptureSession(for mode: CaptureMode) {
        stopCurrentOutputIfNeeded()

        captureSession.beginConfiguration()
        captureSession.outputs.forEach { captureSession.removeOutput($0) }

        switch mode {
        case .photo:
            configurePhotoOutput()
            
        case .video:
            configureVideoOutput()
        }

        captureSession.commitConfiguration()
    }
    
    private func configurePhotoOutput() {
        let photoOutput = AVCapturePhotoOutput()
        if captureSession.canAddOutput(photoOutput) {
            captureSession.addOutput(photoOutput)
        }

        captureModeSegmentedControl.isEnabled = true
    }
    
    private func configureVideoOutput() {
        let movieOutput = AVCaptureMovieFileOutput()
        if captureSession.canAddOutput(movieOutput) {
            captureSession.addOutput(movieOutput)
        }
        isCapturing = false
        captureModeSegmentedControl.isEnabled = true
    }
    
    private func stopCurrentOutputIfNeeded() {
        for output in captureSession.outputs {
            if let movieOutput = output as? AVCaptureMovieFileOutput, movieOutput.isRecording {
                movieOutput.stopRecording()
            }
        }
        isCapturing = false
        captureModeSegmentedControl.isEnabled = true
    }
    
    private func handleCapture() {
        switch self.currentCaptureMode {
        case .photo:
            guard let photoOutput = self.captureSession.outputs.compactMap({ $0 as? AVCapturePhotoOutput }).first else { return }

            self.isCapturing = true
            self.captureModeSegmentedControl.isEnabled = false
            let settings = AVCapturePhotoSettings()
            photoOutput.capturePhoto(with: settings, delegate: self)

        case .video:
            guard let movieOutput = self.captureSession.outputs.compactMap({ $0 as? AVCaptureMovieFileOutput }).first else { return }

            if movieOutput.isRecording {
                movieOutput.stopRecording()
            } else {
                let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
                self.isCapturing = true
                self.captureModeSegmentedControl.isEnabled = false
                movieOutput.startRecording(to: outputURL, recordingDelegate: self)
            }
        }
    }
    
    // MARK: - Lenses
    
    private func handleLensChange(_ lens: LensOption) {
        print("Selected lens: \(lens)")
        guard let newDevice = findCamera(for: lens) else {
            print("No device found for lens: \(lens)")
            return
        }

        do {
            let newInput = try AVCaptureDeviceInput(device: newDevice)

            captureSession.beginConfiguration()

            // Remove existing inputs
            for input in captureSession.inputs {
                captureSession.removeInput(input)
            }

            if captureSession.canAddInput(newInput) {
                captureSession.addInput(newInput)
            }

            captureSession.commitConfiguration()
        } catch {
            print("Failed to switch camera input: \(error)")
        }
    }
    
    private func findCamera(for lens: LensOption) -> AVCaptureDevice? {
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInTelephotoCamera, .builtInUltraWideCamera],
            mediaType: .video,
            position: .back
        ).devices

        switch lens {
        case .ultraWide:
            return devices.first(where: { $0.deviceType == .builtInUltraWideCamera })

        case .wide:
            return devices.first(where: { $0.deviceType == .builtInWideAngleCamera })

        case .tele2x:
            return devices.first(where: { $0.deviceType == .builtInTelephotoCamera && $0.videoZoomFactor <= 2 })

        case .tele5x:
            return devices.first(where: { $0.deviceType == .builtInTelephotoCamera && $0.videoZoomFactor >= 5 })
        }
    }
}

// MARK: - Extension: AVCapturePhotoCaptureDelegate

extension AttachmentCameraViewController: @preconcurrency AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        isCapturing = false
        captureModeSegmentedControl.isEnabled = true
        
        print("\nphoto: \(photo)\n")
    }
}

// MARK: - Extension: AVCaptureFileOutputRecordingDelegate

extension AttachmentCameraViewController: @preconcurrency AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        isCapturing = false
        captureModeSegmentedControl.isEnabled = true
        
        print("\noutputVideoFileURL: \(outputFileURL)\n")
    }
}
