import another_xmpp_swift
@preconcurrency import AVFoundation
import SwiftUI
import UIKit

@MainActor
protocol AttachmentCameraViewControllerDelegate: AnyObject {
    func attachmentCameraViewControllerDidDismiss(_ controller: AttachmentCameraViewController)
}

final class AttachmentCameraViewController: UIViewController {
    // MARK: - Subviews

    private lazy var topOverlayView: UIView = {
        let view = UIView()
        view.backgroundColor = .clear

        return view
    }()

    private lazy var flashButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = buttonBackgroundColor
        config.cornerStyle = .capsule
        config.buttonSize = .medium
        let imageName = isFlashEnabled ? "bolt.fill" : "bolt.slash.fill"
        let image = UIImage(systemName: imageName)?.withConfiguration(UIImage.SymbolConfiguration(pointSize: 14, weight: .bold))
        config.image = image
        config.imagePadding = 0

        let action = UIAction { [weak self] _ in
            guard let self else { return }
            self.isFlashEnabled.toggle()
            let newImageName = self.isFlashEnabled ? "bolt.fill" : "bolt.slash.fill"
            let newImage = UIImage(systemName: newImageName)?.withConfiguration(UIImage.SymbolConfiguration(pointSize: 14, weight: .bold))
            self.flashButton.setImage(newImage, for: .normal)
        }

        let button = UIButton(configuration: config, primaryAction: action)

        return button
    }()

    private lazy var previewContainerView: UIView = {
        let view = UIView()

        return view
    }()

    private lazy var lensSelector: AttachmentCameraLensSelector = {
        let factors = availableZoomFactors(for: device)
        let options = factors.map { LensOption(factor: $0) }
        let view = AttachmentCameraLensSelector(options: options, selected: LensOption(factor: 2.0))
        view.onLensSelected = { [weak self] selectedLens in
            guard let self = self else { return }
            let zoomFactor = selectedLens.factor
            Task {
                do {
                    try await device?.setZoomFactor(zoomFactor)
                } catch {
                    if let captureError = error as? CaptureError {
                        DispatchQueue.main.async {
                            self.showErrorAlert(error: captureError)
                        }
                    }
                }
            }
        }

        return view
    }()

    private lazy var bottomOverlayView: UIView = {
        let view = UIView()
        view.backgroundColor = .clear

        return view
    }()

    private lazy var processingOverlayView: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        view.isHidden = true
        
        return view
    }()

    private lazy var processingActivityIndicator: UIActivityIndicatorView = {
        let indicator = UIActivityIndicatorView(style: .large)
        indicator.color = .white
        indicator.hidesWhenStopped = true
        
        return indicator
    }()

    private lazy var processingLabel: UILabel = {
        let label = UILabel()
        label.text = L10n.Chat.Status.loading
        label.textColor = .white
        label.font = UIFont.systemFont(ofSize: 16, weight: .medium)
        label.textAlignment = .center
        
        return label
    }()

    private lazy var processingStackView: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [processingActivityIndicator, processingLabel])
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .center
        
        return stack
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
            guard !self.isProcessingCapture else { return }
            self.previewLayer.opacity = 0
            self.dismiss(animated: true) {
                self.delegate?.attachmentCameraViewControllerDidDismiss(self)
            }
        }

        let button = UIButton(configuration: config, primaryAction: action)

        return button
    }()

    private lazy var shutterButton: UIButton = {
        let button = UIButton(type: .custom)

        let action = UIAction { [weak self] _ in
            guard let self else { return }
            guard !self.isProcessingCapture else { return }

            let isVideoRecordingInProgress = self.captureSession.outputs
                .compactMap { $0 as? AVCaptureMovieFileOutput }
                .first?
                .isRecording == true
            guard !self.isCapturing || isVideoRecordingInProgress else { return }

            do {
                try handleCapture()
            } catch {
                if let captureError = error as? CaptureError {
                    showErrorAlert(error: captureError)
                }
            }
        }

        button.addAction(action, for: .touchUpInside)

        button.backgroundColor = .clear
        button.layer.cornerRadius = shutterButtonWidth / 2
        button.layer.borderWidth = 4
        button.layer.borderColor = UIColor.white.cgColor
        button.clipsToBounds = true

        return button
    }()

    private lazy var flipCameraButton: UIButton = {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = buttonBackgroundColor
        config.cornerStyle = .capsule
        config.buttonSize = .medium
        let image = UIImage(systemName: "arrow.trianglehead.2.clockwise.rotate.90")?.withConfiguration(UIImage.SymbolConfiguration(pointSize: 14, weight: .bold))
        config.image = image
        config.imagePadding = 0
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)

        let action = UIAction { [weak self] _ in
            guard let self else { return }
            flipCamera()
        }

        let button = UIButton(configuration: config, primaryAction: action)

        return button
    }()

    // MARK: - Other stored properties

    private let fileManager: AnotherFileManager
    private lazy var compressService: MediaCompressorService = {
        let compressor = MediaCompressorService()

        return compressor
    }()

    private let isEncrypted: Bool
    private let maxSizeBytes: Int?

    private let context = CIContext(options: nil)

    weak var delegate: AttachmentCameraViewControllerDelegate?

    let previewLayer: AVCaptureVideoPreviewLayer
    private let captureSession: AVCaptureSession
    private var currentCaptureMode: CaptureMode = .photo {
        willSet {
            UIView.animate(withDuration: 0.1) {
                self.shutterButton.transform = .identity
                if let innerCircle = self.shutterButton.subviews.first {
                    innerCircle.backgroundColor = newValue == .video ? .red : .white
                }
            }
        }
    }

    private var isCapturing: Bool = false
    private var isProcessingCapture: Bool = false

    private let buttonBackgroundColor = UIColor(Color.Material.Elements.active)

    private let lensSelectorHeight: CGFloat = 44
    private let shutterButtonWidth: CGFloat = 80

    private var device: AVCaptureDevice?

    private var isFlashEnabled = false

    private let currentUserJid: String

    /// Closure that will process fileURL from camera. It is set from outside and fileURL is processed somewhere outside of this controller. This controller just passes fileURL
    private let completion: () -> Void

    // MARK: - Shutter inner circle constraints

    private var innerCircleWidthConstraint: NSLayoutConstraint?
    private var innerCircleHeightConstraint: NSLayoutConstraint?

    // MARK: - Init

    init(
        fileManager: AnotherFileManager,
        context: CameraPresentationContext,
        currentUserJid: String,
        isEncrypted: Bool,
        maxSizeBytes: Int?,
        completion: @escaping () -> Void
    ) {
        self.fileManager = fileManager
        context.previewLayer.removeFromSuperlayer()
        captureSession = context.session
        previewLayer = context.previewLayer
        device = context.device
        try? context.device.setZoomFactor(2.0)

        self.currentUserJid = currentUserJid

        self.completion = completion
        self.isEncrypted = isEncrypted
        self.maxSizeBytes = maxSizeBytes

        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - VC lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .black

        updateFlashButtonVisibility(for: device)

        setupConstraints()

        lensSelector.layer.cornerRadius = lensSelectorHeight / 2

        configureCaptureSession(for: currentCaptureMode)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer.frame = previewContainerView.bounds
    }
}

// MARK: - Extension: Constraints

extension AttachmentCameraViewController {
    private func setupConstraints() {
        setupTopOverlayConstraints()
        setupFlashToggleButtonConstraints()
        setupPreviewConstraints()
        setupBottomOverlayConstraints()
        setupCloseButtonConstraints()
        setupCaptureModeSegmentedControlConstraints()
        setupShutterButtonConstraints()
        setupLensSelectorConstraints()
        setupFlipCameraButtonConstraints()
        setupProcessingOverlayConstraints()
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

    private func setupFlashToggleButtonConstraints() {
        flashButton.translatesAutoresizingMaskIntoConstraints = false
        topOverlayView.addSubview(flashButton)

        NSLayoutConstraint.activate([
            flashButton.leadingAnchor.constraint(equalTo: topOverlayView.leadingAnchor, constant: 16),
            flashButton.centerYAnchor.constraint(equalTo: topOverlayView.centerYAnchor)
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

        let widthConstraint = innerCircle.widthAnchor.constraint(equalToConstant: 64)
        innerCircleWidthConstraint = widthConstraint
        let heightConstraint = innerCircle.heightAnchor.constraint(equalToConstant: 64)
        innerCircleHeightConstraint = heightConstraint
        NSLayoutConstraint.activate([
            innerCircle.centerXAnchor.constraint(equalTo: shutterButton.centerXAnchor),
            innerCircle.centerYAnchor.constraint(equalTo: shutterButton.centerYAnchor),
            widthConstraint,
            heightConstraint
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

    private func setupFlipCameraButtonConstraints() {
        flipCameraButton.translatesAutoresizingMaskIntoConstraints = false
        bottomOverlayView.addSubview(flipCameraButton)

        NSLayoutConstraint.activate([
            flipCameraButton.trailingAnchor.constraint(equalTo: bottomOverlayView.trailingAnchor, constant: -16),
            flipCameraButton.centerYAnchor.constraint(equalTo: bottomOverlayView.centerYAnchor)
        ])
    }

    private func setupProcessingOverlayConstraints() {
        processingOverlayView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(processingOverlayView)

        NSLayoutConstraint.activate([
            processingOverlayView.topAnchor.constraint(equalTo: view.topAnchor),
            processingOverlayView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            processingOverlayView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            processingOverlayView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        processingStackView.translatesAutoresizingMaskIntoConstraints = false
        processingOverlayView.addSubview(processingStackView)

        NSLayoutConstraint.activate([
            processingStackView.centerXAnchor.constraint(equalTo: processingOverlayView.centerXAnchor),
            processingStackView.centerYAnchor.constraint(equalTo: processingOverlayView.centerYAnchor)
        ])
    }
}

// MARK: - Extension: Camera related

extension AttachmentCameraViewController {
    private func setProcessing(_ isProcessing: Bool) {
        isProcessingCapture = isProcessing
        processingOverlayView.isHidden = !isProcessing

        if isProcessing {
            view.bringSubviewToFront(processingOverlayView)
            processingActivityIndicator.startAnimating()
        } else {
            processingActivityIndicator.stopAnimating()
        }

        let controlsEnabled = !isProcessing
        shutterButton.isEnabled = controlsEnabled
        closeButton.isEnabled = controlsEnabled
        flipCameraButton.isEnabled = controlsEnabled
        flashButton.isEnabled = controlsEnabled
        lensSelector.isUserInteractionEnabled = controlsEnabled
        lensSelector.alpha = controlsEnabled ? 1 : 0.5
        captureModeSegmentedControl.isEnabled = controlsEnabled && !isCapturing
    }

    private func handleProcessingFailure(_ captureError: CaptureError) {
        isCapturing = false
        setProcessing(false)
        animateShutterButton(isRecording: false)
        showErrorAlert(error: captureError)
    }

    private func finishAfterSuccessfulSend() {
        isCapturing = false
        setProcessing(false)
        animateShutterButton(isRecording: false)
        previewLayer.opacity = 0
        dismiss(animated: true) {
            self.delegate?.attachmentCameraViewControllerDidDismiss(self)
            self.completion()
        }
    }

    private func serializedContainerData(_ container: FileContainer) throws -> Data {
        guard let data = container.toData() else {
            throw CaptureError.unableToWriteData(
                underlying: NSError(
                    domain: "AttachmentCameraViewController",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Unable to serialize file container"]
                )
            )
        }
        return data
    }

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

    private func handleCapture() throws {
        switch currentCaptureMode {
        case .photo:
            guard let photoOutput = captureSession.outputs.compactMap({ $0 as? AVCapturePhotoOutput }).first else {
                throw CaptureError.noOutput
            }

            isCapturing = true
            captureModeSegmentedControl.isEnabled = false
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            settings.embeddedThumbnailPhotoFormat = [
                AVVideoCodecKey: AVVideoCodecType.jpeg,
                AVVideoWidthKey: 200,
                AVVideoHeightKey: 200
            ]
            if device?.isFlashAvailable == true {
                settings.flashMode = isFlashEnabled ? .on : .off
            }
            photoOutput.capturePhoto(with: settings, delegate: self)
            animateShutterButtonTap()

        case .video:
            guard let movieOutput = captureSession.outputs.compactMap({ $0 as? AVCaptureMovieFileOutput }).first else {
                throw CaptureError.noOutput
            }

            if movieOutput.isRecording {
                movieOutput.stopRecording()
            } else {
                Task {
                    try await startRecordingVideo(movieOutput: movieOutput)
                }
            }
        }
    }

    private func startRecordingVideo(movieOutput: AVCaptureMovieFileOutput) async throws {
        do {
            let directory = try await fileManager.directoryForUser(withJid: currentUserJid)
            let filename = "\(Int(Date().timeIntervalSince1970)).mov"
            let outputURL = directory.appendingPathComponent(filename)

            isCapturing = true
            captureModeSegmentedControl.isEnabled = false
            movieOutput.startRecording(to: outputURL, recordingDelegate: self)
            animateShutterButton(isRecording: true)
        } catch {
            throw CaptureError.unableToCreateDirectory(underlying: error)
        }
    }

    // MARK: - Shutter Button Animation

    private func animateShutterButtonTap() {
        UIView.animate(
            withDuration: 0.1,
            animations: {
                self.shutterButton.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
                self.shutterButton.layer.borderColor = UIColor.lightGray.cgColor
            },
            completion: { _ in
                UIView.animate(withDuration: 0.1) {
                    self.shutterButton.transform = .identity
                    self.shutterButton.layer.borderColor = UIColor.white.cgColor
                }
            }
        )
    }

    private func animateShutterButton(isRecording: Bool) {
        guard let innerCircle = shutterButton.subviews.first else { return }

        let newSize: CGFloat = isRecording ? 36 : 64
        let newCornerRadius: CGFloat = isRecording ? 8 : newSize / 2

        innerCircleWidthConstraint?.constant = newSize
        innerCircleHeightConstraint?.constant = newSize

        UIView.animate(withDuration: 0.25) {
            self.view.layoutIfNeeded()
            innerCircle.layer.cornerRadius = newCornerRadius
        }
    }

    // MARK: - Error

    private func showErrorAlert(error: CaptureError) {
        let alert = UIAlertController(title: L10n.Camera.Error.Alert.title, message: error.localizedDescription, preferredStyle: .alert)

        let action = UIAlertAction(title: L10n.Global.ok, style: .default)
        alert.addAction(action)

        present(alert, animated: true)
    }

    // MARK: - Zoom

    func availableZoomFactors(for device: AVCaptureDevice?) -> [CGFloat] {
        guard let device else { return [] }
        let possible: [CGFloat] = [1.0, 2.0, 4.0, 10.0]
        let range = device.minAvailableVideoZoomFactor ... device.maxAvailableVideoZoomFactor
        return possible.filter { range.contains($0) }
    }

    // MARK: - Flip

    private func flipCamera() {
        guard let currentDevice = device else { return }

        let newPosition: AVCaptureDevice.Position = currentDevice.position == .back ? .front : .back

        guard let newDevice = AVCaptureDevice.videoDevice(for: newPosition) else {
            showErrorAlert(error: CaptureError.noDevice)
            return
        }

        do {
            try newDevice.configureDefaults()
            device = newDevice

            // lensSelector update
            lensSelector.isHidden = newPosition == .front

            // reconfiguring session
            captureSession.beginConfiguration()
            if let currentInput = captureSession.inputs.first {
                captureSession.removeInput(currentInput)
            }
            
            if let newInput = try? AVCaptureDeviceInput(device: newDevice), captureSession.canAddInput(newInput) {
                captureSession.addInput(newInput)
            }
            
            captureSession.commitConfiguration()

            let zoomFactor: CGFloat = newPosition == .front ? 1.0 : lensSelector.selectedLens.factor
            try newDevice.setZoomFactor(zoomFactor)

            updateFlashButtonVisibility(for: device)
        } catch {
            if let captureError = error as? CaptureError {
                showErrorAlert(error: captureError)
            }
        }
    }

    // MARK: - Flash

    private func updateFlashButtonVisibility(for device: AVCaptureDevice?) {
        let isAvailable = device?.isFlashAvailable == true
        flashButton.isHidden = !isAvailable
    }
}

// MARK: - Extension: AVCapturePhotoCaptureDelegate

extension AttachmentCameraViewController: @preconcurrency AVCapturePhotoCaptureDelegate {
    func photoOutput(_: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            DispatchQueue.main.async {
                self.handleProcessingFailure(CaptureError.photoError(underlying: error))
            }
            return
        }

        guard let photoData = photo.fileDataRepresentation() else {
            DispatchQueue.main.async {
                self.handleProcessingFailure(.noFileDataRepresentation)
            }
            return
        }

        let thumbnailData: Data?
        if let pixelBuffer = photo.previewPixelBuffer {
            thumbnailData = pixelBuffer.jpegData(context: context)
        } else {
            thumbnailData = generateThumbnail(from: photoData, maxDimension: 200)
        }

        DispatchQueue.main.async {
            self.setProcessing(true)
        }

        Task {
            do {
                let filetype = "jpeg"
                var container = FileContainer(file: photoData, thumbnail: thumbnailData, filetype: filetype) // format was selected when we created AVCapturePhotoSettings
                if let maxSizeBytes {
                    if photoData.count + Const.overheadSizeBytes > maxSizeBytes {
                        let compressedData = try await compressService.compressPhoto(container: container, targetSizeBytes: maxSizeBytes)
                        container = FileContainer(file: compressedData, thumbnail: thumbnailData, filetype: filetype)
                    }
                }

                let filename = container.uuid
                let outputURL = try await fileManager.directoryForUser(withJid: currentUserJid).appendingPathComponent(filename)

                var keys: FileContainer.Keys?
                if isEncrypted {
                    let generatedKeys = try FileContainer.generateKeys()
                    try container.encrypt(with: generatedKeys)
                    keys = generatedKeys
                }

                let containerData = try serializedContainerData(container)
                try containerData.write(to: outputURL)
                let wrapper = FileContainerWrapper(container: container, keys: keys)

                await appStore.send(.conversation(.sendAttachment(wrapper)))
                await MainActor.run {
                    self.finishAfterSuccessfulSend()
                }
            } catch {
                let captureError = CaptureError.unableToWriteData(underlying: error)
                await MainActor.run {
                    self.handleProcessingFailure(captureError)
                }
            }
        }
    }

    private func generateThumbnail(from data: Data, maxDimension: CGFloat) -> Data? {
        guard let image = UIImage(data: data) else { return nil }

        let aspectRatio = image.size.width / image.size.height
        var targetSize: CGSize

        if aspectRatio > 1 {
            // horizontal
            targetSize = CGSize(width: maxDimension, height: maxDimension / aspectRatio)
        } else {
            // vertical or square
            targetSize = CGSize(width: maxDimension * aspectRatio, height: maxDimension)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        format.opaque = false

        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)

        let thumbnail = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        return thumbnail.jpegData(compressionQuality: 1)
    }
}

// MARK: - Extension: AVCaptureFileOutputRecordingDelegate

extension AttachmentCameraViewController: @preconcurrency AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from _: [AVCaptureConnection], error: Error?) {
        if let error {
            DispatchQueue.main.async {
                let captureError = CaptureError.unableToWriteData(underlying: error)
                self.handleProcessingFailure(captureError)
            }
        } else {
            DispatchQueue.main.async {
                self.setProcessing(true)
            }

            Task {
                do {
                    let data = try Data(contentsOf: outputFileURL)
                    let thumbnailData = try await generateVideoThumbnail(from: outputFileURL)
                    let filetype = "mov"
                    var container = FileContainer(file: data, thumbnail: thumbnailData, filetype: filetype)
                    if let maxSizeBytes {
                        if data.count + Const.overheadSizeBytes > maxSizeBytes {
                            let compressedData = try await compressService.compressVideo(at: outputFileURL, targetSizeBytes: maxSizeBytes)
                            container = FileContainer(file: compressedData, thumbnail: thumbnailData, filetype: filetype)
                        }
                    }

                    var keys: FileContainer.Keys?
                    if isEncrypted {
                        let generatedKeys = try FileContainer.generateKeys()
                        try container.encrypt(with: generatedKeys)
                        keys = generatedKeys
                    }

                    let filename = container.uuid
                    let directory = try await fileManager.directoryForUser(withJid: currentUserJid)
                    let url = directory.appendingPathComponent(filename)

                    try container.file.write(to: url)
                    let wrapper = FileContainerWrapper(container: container, keys: keys)
                    try await fileManager.removeItem(at: outputFileURL)
                    await appStore.send(.conversation(.sendAttachment(wrapper)))
                    await MainActor.run {
                        self.finishAfterSuccessfulSend()
                    }
                } catch {
                    let captureError: CaptureError
                    if let typedError = error as? CaptureError {
                        captureError = typedError
                    } else {
                        captureError = CaptureError.unableToWriteData(underlying: error)
                    }
                    await MainActor.run {
                        self.handleProcessingFailure(captureError)
                    }
                }
            }
        }
    }

    private func generateVideoThumbnail(from url: URL, maxSize: CGFloat = 200) async throws -> Data {
        let asset = AVURLAsset(url: url)
        let imageGenerator = AVAssetImageGenerator(asset: asset)

        imageGenerator.appliesPreferredTrackTransform = true // use video orientation
        imageGenerator.maximumSize = CGSize(width: maxSize, height: maxSize)

        let time = CMTime(seconds: 0, preferredTimescale: 600) // the first frame

        let uiImage: UIImage
        do {
            let cgImage: CGImage = try await withCheckedThrowingContinuation { continuation in
                imageGenerator.generateCGImageAsynchronously(for: time) { image, _, error in
                    if let error {
                        continuation.resume(throwing: AssetExportError.unableToGetData(underlying: error))
                        return
                    }

                    guard let image else {
                        continuation.resume(throwing: AssetExportError.noThumbnailData)
                        return
                    }

                    continuation.resume(returning: image)
                }
            }
            uiImage = UIImage(cgImage: cgImage)
            if let data = uiImage.jpegData(compressionQuality: 1) {
                return data
            } else {
                throw CaptureError.unableToGetThumbnailData
            }
        } catch {
            throw CaptureError.unableToGenerateThumbnail(underlying: error)
        }
    }
}
