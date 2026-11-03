#if os(iOS)
import AnotherComponents
import AnotherDesign
import AVFoundation
import SwiftUI
import UIKit

/// A round video message, Telegram's: the front camera in a circle, Record
/// and Stop (a minute at most), then the square middle of it, 384 points a
/// side, as an mp4 to send.
struct VideoNoteSheet: View {
    let onDone: (URL, TimeInterval) -> Void
    @State private var camera = VideoNoteCamera()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.large) {
                Spacer()
                CameraPreview(session: camera.session)
                    .frame(width: 280, height: 280)
                    .clipShape(.circle)
                    .overlay { Circle().strokeBorder(camera.isRecording ? Color.negative : Color.secondary.opacity(0.3), lineWidth: 4) }
                Text(Duration.seconds(camera.elapsed).formatted(.time(pattern: .minuteSecond))).monospacedDigit().foregroundStyle(.secondary)
                if let problem = camera.problem { Text(verbatim: problem).foregroundStyle(.negative).multilineTextAlignment(.center) }
                Spacer()
                Button {
                    if camera.isRecording { camera.stop() } else { camera.start() }
                } label: {
                    Image(systemName: camera.isRecording ? "stop.fill" : "circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(Color.negative, in: .circle)
                }
                .disabled(!camera.isReady || camera.isFinishing)
                .accessibilityLabel(camera.isRecording ? Text("Stop", bundle: .module) : Text("Record", bundle: .module))
                .accessibilityIdentifier("videonote.record")
            }
            .padding()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module)) { dismiss() }
                }
            }
            .task { await camera.prepare() }
            .onDisappear { camera.close() }
            .onChange(of: camera.finished?.0) {
                guard let (file, length) = camera.finished else { return }
                onDone(file, length)
                dismiss()
            }
        }
    }
}

/// The front camera and microphone into a movie file, then cropped square.
@MainActor
@Observable
final class VideoNoteCamera: NSObject, AVCaptureFileOutputRecordingDelegate {
    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private(set) var isReady = false
    private(set) var isRecording = false
    private(set) var isFinishing = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var problem: String?
    private(set) var finished: (URL, TimeInterval)?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    func prepare() async {
        guard await AVCaptureDevice.requestAccess(for: .video), await AVCaptureDevice.requestAccess(for: .audio) else {
            problem = String(localized: "Allow the camera and the microphone in Settings to record a video message.", bundle: .module)
            return
        }
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let video = try? AVCaptureDeviceInput(device: camera)
        else {
            problem = String(localized: "There is no camera to record with.", bundle: .module)
            return
        }
        session.beginConfiguration()
        session.sessionPreset = .high
        if session.canAddInput(video) { session.addInput(video) }
        if let mic = AVCaptureDevice.default(for: .audio), let audio = try? AVCaptureDeviceInput(device: mic), session.canAddInput(audio) {
            session.addInput(audio)
        }
        output.maxRecordedDuration = CMTime(seconds: 60, preferredTimescale: 600)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        let box = SessionBox(session: session)
        await Task.detached { box.session.startRunning() }.value
        isReady = true
    }

    func start() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("note-\(UUID().uuidString).mov")
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.isVideoMirrored = true
        }
        output.startRecording(to: url, recordingDelegate: self)
        isRecording = true
        elapsed = 0
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                self?.elapsed = self?.output.recordedDuration.seconds ?? 0
            }
        }
    }

    func stop() { output.stopRecording() }

    func close() {
        ticker?.cancel()
        if output.isRecording { output.stopRecording() }
        let box = SessionBox(session: session)
        Task.detached { box.session.stopRunning() }
    }

    nonisolated func fileOutput(_: AVCaptureFileOutput, didFinishRecordingTo url: URL, from _: [AVCaptureConnection], error: Error?) {
        Task { @MainActor in await self.finish(url) }
    }

    private func finish(_ url: URL) async {
        ticker?.cancel()
        isRecording = false
        isFinishing = true
        defer { isFinishing = false }
        do {
            let (square, length) = try await Self.square(url)
            guard length >= 1 else { return }
            finished = (square, length)
        } catch {
            problem = error.localizedDescription
        }
    }

    /// The middle square of the recording, 384 a side, as an mp4.
    nonisolated static func square(_ url: URL) async throws -> (URL, TimeInterval) {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
        let (natural, transform, duration) = try await (track.load(.naturalSize), track.load(.preferredTransform), asset.load(.duration))
        let shown = natural.applying(transform)
        let (width, height) = (abs(shown.width), abs(shown.height))
        let side = min(width, height)
        let scale = 384 / side
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        // Upright, then the middle square moved to the origin, then scaled down.
        var placed = transform
        let upright = CGRect(origin: .zero, size: natural).applying(transform)
        placed = placed.concatenating(CGAffineTransform(translationX: -upright.minX - (width - side) / 2, y: -upright.minY - (height - side) / 2))
        placed = placed.concatenating(CGAffineTransform(scaleX: scale, y: scale))
        layer.setTransform(placed, at: .zero)
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.renderSize = CGSize(width: 384, height: 384)
        composition.frameDuration = CMTime(value: 1, timescale: 30)
        composition.instructions = [instruction]
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality) else { throw CocoaError(.fileWriteUnknown) }
        let target = url.deletingPathExtension().appendingPathExtension("mp4")
        export.videoComposition = composition
        try await export.export(to: target, as: .mp4)
        return (target, duration.seconds)
    }
}

/// AVCaptureSession is safe to start and stop off the main thread, as Apple asks.
private struct SessionBox: @unchecked Sendable {
    let session: AVCaptureSession
}

/// The camera's live picture, filling its frame.
private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer } // swiftlint:disable:this force_cast
    }

    func makeUIView(context _: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_: PreviewView, context _: Context) {}
}
#endif
