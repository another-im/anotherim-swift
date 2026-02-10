import Foundation
import WebRTC

enum WebRTCAsyncError: Error {
    case missingResult
    case connectionCreateError
}

extension RTCPeerConnection {
    func setLocalDescriptionAsync(_ description: RTCSessionDescription) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            setLocalDescription(description) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func setRemoteDescriptionAsync(_ description: RTCSessionDescription) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            setRemoteDescription(description) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func offerDTOAsync(constraints: RTCMediaConstraints) async throws -> SdpDTO {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<SdpDTO, Error>) in
            offer(for: constraints) { description, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let description else {
                    continuation.resume(throwing: WebRTCAsyncError.missingResult)
                    return
                }
                continuation.resume(returning: SdpDTO.fromRTC(description))
            }
        }
    }

    func answerDTOAsync(constraints: RTCMediaConstraints) async throws -> SdpDTO {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<SdpDTO, Error>) in
            answer(for: constraints) { description, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let description else {
                    continuation.resume(throwing: WebRTCAsyncError.missingResult)
                    return
                }
                continuation.resume(returning: SdpDTO.fromRTC(description))
            }
        }
    }
}
