import Foundation
import SwiftUI

struct CallScreen: View {
    let call: Call
    @ObservedObject var calls: CallsModel
    @State private var now = Date()

    var body: some View {
        ZStack {
            if call.isVideo {
                videoLayer
            } else {
                Color.clear.gradientBackground()
            }

            VStack(spacing: 28) {
                Spacer()
                header
                Spacer()
                actions
                    .padding(.bottom, 40)
            }
            .padding(.horizontal, UIConstants.Padding.default)
        }
        .ignoresSafeArea()
        .task {
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var videoLayer: some View {
        ZStack(alignment: .topTrailing) {
            WebRTCRenderView(kind: .remote, mirrored: false)
                .opacity(call.isRemoteVideoAvailable ? 1 : 0)
                .background(Color.black)
                .ignoresSafeArea()

            WebRTCRenderView(kind: .local, mirrored: true)
                .frame(width: 118, height: 176)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .opacity(call.isLocalVideoAvailable ? 1 : 0)
                .padding(.top, 52)
                .padding(.trailing, 16)
        }
        .background(Color.black)
        .onAppear {
            calls.attachRenderers()
        }
    }

    private var header: some View {
        VStack(spacing: 20) {
            if !call.isVideo {
                SharedAvatarView(iconType: .charCircle(call.name), iconSize: .large)
            }

            VStack(spacing: 6) {
                Text(call.name)
                    .font(.head2semibold)
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(status)
                    .font(.body3)
                    .foregroundStyle(.white.opacity(0.78))
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 18) {
            if call.isIncomingRinging {
                callButton("phone.down.fill", .red) {
                    calls.end(call.id)
                }
                callButton("phone.fill", .green) {
                    calls.answer(call.id)
                }
            } else {
                callButton(call.isMuted ? "mic.slash.fill" : "mic.fill", .white.opacity(0.18)) {
                    calls.toggleMute()
                }
                callButton(call.isSpeakerEnabled ? "speaker.wave.2.fill" : "speaker.fill", .white.opacity(0.18)) {
                    calls.toggleSpeaker()
                }
                if call.isVideo {
                    callButton(call.isVideoEnabled ? "video.fill" : "video.slash.fill", .white.opacity(0.18)) {
                        calls.toggleVideo()
                    }
                    callButton("camera.rotate.fill", .white.opacity(0.18)) {
                        calls.switchCamera()
                    }
                }
                callButton("phone.down.fill", .red) {
                    calls.end(call.id)
                }
            }
        }
    }

    private func callButton(_ systemName: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(Circle().fill(color))
        }
        .buttonStyle(.plain)
    }

    private var status: String {
        switch call.phase {
        case .preparing:
            return "Preparing…"

        case .ringing:
            return call.direction == .incoming ? "Incoming call" : "Ringing…"

        case .connecting:
            return "Connecting…"

        case .connected:
            return duration

        case .ending:
            return "Ending…"

        case let .finished(reason):
            return label(reason)
        }
    }

    private var duration: String {
        guard let connectedAt = call.connectedAt else { return "Active" }
        let seconds = max(0, Int(now.timeIntervalSince(connectedAt)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private func label(_ reason: Call.FinishReason) -> String {
        switch reason {
        case .busy:
            return "Busy"

        case .retracted:
            return "Canceled"

        case .acceptedElsewhere:
            return "Answered elsewhere"

        case .permissionDenied:
            return "Permission denied"

        case .failed:
            return "Call failed"

        case .ended:
            return "Finished"
        }
    }
}
