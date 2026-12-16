#if !targetEnvironment(macCatalyst)
    import AVKit
    import Combine
    import SwiftUI
    import UIKit

    /// A live video call in the system's picture in picture once it is folded into the bar or the app is left: the
    /// peer's video, or their picture with a short caption while their camera is off or they hold the call
    /// (`ActiveCall.isRemoteVideoReady`). The call's window makes it, its whole frame the source the picture shrinks
    /// from and grows back to. Its restore button, a tap on the bar or the app brought back give the call's screen back;
    /// closed by its cross the call goes on under the bar, and it comes again the next time the app is left. The peer's
    /// frames reach it only while it shows (`CallSystemPiPFrames`).
    @MainActor
    final class CallSystemPiP: NSObject {
        private let calls: CallsModel
        private let source = UIView()
        private let content: CallSystemPiPContent
        private let frames: CallSystemPiPFrames
        private var controller: AVPictureInPictureController?
        private var isActive = false
        /// a stop on its way, the system's or ours: it is not asked again
        private var isStopping = false
        private var watches: Set<AnyCancellable> = []

        init(window: UIWindow, calls: CallsModel, avatars: AvatarService) {
            let content = CallSystemPiPContent(avatars: avatars)
            self.calls = calls
            self.content = content
            frames = CallSystemPiPFrames(renderer: content.displayLayer.sampleBufferRenderer) { [weak content] in
                content?.turn($0)
            }
            super.init()
            source.frame = window.bounds
            source.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            source.isUserInteractionEnabled = false
            window.insertSubview(source, at: 0)
            calls.$activeCall
                .sink { [weak self] in self?.callChanged($0) }
                .store(in: &watches)
            calls.$isMinimised
                .removeDuplicates()
                .dropFirst()
                .sink { [weak self] in self?.minimisedChanged($0) }
                .store(in: &watches)
            NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
                .sink { [weak self] _ in self?.cameBack() }
                .store(in: &watches)
        }

        func close() {
            watches.removeAll()
            end()
            source.removeFromSuperview()
        }

        private func callChanged(_ call: ActiveCall?) {
            guard CallPresentation.offersSystemPiP(call) else {
                end()
                return
            }
            if controller == nil {
                let controller = AVPictureInPictureController(
                    contentSource: .init(activeVideoCallSourceView: source, contentViewController: content)
                )
                controller.canStartPictureInPictureAutomaticallyFromInline = true
                controller.delegate = self
                self.controller = controller
            }
            if isActive, let call {
                show(call)
            }
        }

        /// folded, it goes on in picture in picture; brought back, picture in picture is let go
        private func minimisedChanged(_ minimised: Bool) {
            if minimised {
                controller?.startPictureInPicture()
            } else {
                stop()
            }
        }

        /// the app back in front over picture in picture: the call's screen again, a moment after the return
        private func cameBack() {
            guard isActive else { return }
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, isActive, !isStopping else { return }
                calls.restore()
                stop()
            }
        }

        private func stop() {
            guard isActive, !isStopping, let controller else { return }
            isStopping = true
            controller.stopPictureInPicture()
        }

        /// the call over or no longer a live video one: the system is told the call's source is gone
        private func end() {
            guard let controller else { return }
            if isActive {
                controller.stopPictureInPicture()
                stopped()
            }
            controller.contentSource = nil
            self.controller = nil
        }

        private func show(_ call: ActiveCall) {
            let video = call.isRemoteVideoReady
            let wasVideo = frames.isEnabled
            frames.isEnabled = video
            if !video, wasVideo {
                content.displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
            }
            content.show(call, video: video)
        }

        private func stopped() {
            guard isActive else { return }
            isActive = false
            isStopping = false
            calls.rendererRegistry.detachExtraRemote()
            frames.isEnabled = false
            content.displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
            calls.setSystemPiPActive(false)
        }
    }

    /// AVKit does not say on which thread it calls its delegate: each call is done on the main actor, at once when it
    /// comes on the main thread, else queued there behind the ones before it
    extension CallSystemPiP: AVPictureInPictureControllerDelegate {
        nonisolated func pictureInPictureControllerWillStartPictureInPicture(_: AVPictureInPictureController) {
            Self.onMain { [self] in
                guard let call = calls.activeCall else { return }
                isActive = true
                isStopping = false
                show(call)
                calls.rendererRegistry.attachExtraRemote(frames)
                calls.setSystemPiPActive(true)
            }
        }

        nonisolated func pictureInPictureController(_: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error) {
            Self.onMain { [self] in
                calls.log("system picture in picture did not start", error: error)
            }
        }

        nonisolated func pictureInPictureControllerWillStopPictureInPicture(_: AVPictureInPictureController) {
            Self.onMain { [self] in
                isStopping = true
            }
        }

        nonisolated func pictureInPictureControllerDidStopPictureInPicture(_: AVPictureInPictureController) {
            Self.onMain { [self] in
                stopped()
            }
        }

        nonisolated func pictureInPictureController(
            _: AVPictureInPictureController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            let reply = RestoreReply(completionHandler)
            Self.onMain { [self] in
                isStopping = true
                let restores = controller != nil && CallPresentation.offersSystemPiP(calls.activeCall)
                if restores {
                    calls.restore()
                }
                reply.send(restores)
            }
        }

        private nonisolated static func onMain(_ work: @escaping @MainActor @Sendable () -> Void) {
            if Thread.isMainThread {
                MainActor.assumeIsolated(work)
            } else {
                DispatchQueue.main.async { MainActor.assumeIsolated(work) }
            }
        }
    }

    /// AVKit's handler for the restore, taken to the main actor and called there once
    private final class RestoreReply: @unchecked Sendable {
        private let handler: (Bool) -> Void

        init(_ handler: @escaping (Bool) -> Void) {
            self.handler = handler
        }

        func send(_ restored: Bool) {
            handler(restored)
        }
    }

    /// What picture in picture draws: the peer's video turned upright and filling it, or their picture on a dark
    /// ground with a short caption.
    private final class CallSystemPiPContent: AVPictureInPictureVideoCallViewController {
        let displayLayer = AVSampleBufferDisplayLayer()
        private let video = UIView()
        private let placeholder: UIHostingController<CallSystemPiPPlaceholder>
        private var geometry: CallSystemPiPFrames.Geometry?

        init(avatars: AvatarService) {
            placeholder = UIHostingController(rootView: CallSystemPiPPlaceholder(avatars: avatars, call: nil))
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder _: NSCoder) {
            nil
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            displayLayer.videoGravity = .resizeAspect
            video.layer.addSublayer(displayLayer)
            view.addSubview(video)
            addChild(placeholder)
            placeholder.view.backgroundColor = .clear
            view.addSubview(placeholder.view)
            placeholder.didMove(toParent: self)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            placeholder.view.frame = view.bounds
            layOutVideo()
        }

        func show(_ call: ActiveCall, video shown: Bool) {
            placeholder.rootView = CallSystemPiPPlaceholder(avatars: placeholder.rootView.avatars, call: call)
            placeholder.view.isHidden = shown
            video.isHidden = !shown
        }

        /// the window takes the picture's shape, the picture is turned upright in it
        func turn(_ geometry: CallSystemPiPFrames.Geometry) {
            self.geometry = geometry
            preferredContentSize = geometry.size
            if isViewLoaded {
                layOutVideo()
            }
        }

        private func layOutVideo() {
            let bounds = view.bounds
            let sideways = !(geometry?.quarterTurns ?? 0).isMultiple(of: 2)
            video.transform = .identity
            video.bounds = CGRect(origin: .zero, size: sideways ? CGSize(width: bounds.height, height: bounds.width) : bounds.size)
            video.center = CGPoint(x: bounds.midX, y: bounds.midY)
            video.transform = geometry?.transform ?? .identity
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            displayLayer.frame = video.bounds
            CATransaction.commit()
        }
    }

    /// The peer's picture on a dark ground, one short caption under it: the call on hold, their camera off.
    private struct CallSystemPiPPlaceholder: View {
        @ObservedObject var avatars: AvatarService
        let call: ActiveCall?

        var body: some View {
            GeometryReader { proxy in
                if let call {
                    VStack(spacing: SharedStyle.Space.x8) {
                        CallPeerPicture(
                            call: call,
                            picture: avatars.image(for: call.peer, account: call.account),
                            size: (min(proxy.size.width, proxy.size.height) * 0.4).rounded()
                        )
                        if let note = call.peerPauseNote {
                            Text(note)
                                .font(SharedStyle.Fonts.footnote)
                                .foregroundStyle(SharedStyle.Colors.Shape.white.opacity(0.72))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }
                    }
                    .padding(SharedStyle.Space.x8)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .background(SharedStyle.Colors.Shape.black)
        }
    }
#endif
