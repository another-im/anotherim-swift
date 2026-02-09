import CallKit
import Foundation

enum CallEvent: Sendable {
    case one
    case two
}

final actor CallService {
    var events: AsyncStream<CallEvent> { eventStream }
    private let (eventStream, eventContinuation) = AsyncStream.makeStream(of: CallEvent.self, bufferingPolicy: .unbounded)

    func engage() {
        print("here call service is really started")
    }

    func startOutgoing(peer: String, media: CallMedia, name: String?) {
        print(peer, media, name)
    }
}
