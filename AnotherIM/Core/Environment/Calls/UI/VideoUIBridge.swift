import Foundation
import WebRTC

// @MainActor
// final class VideoUIBridge {
//     private weak var localRenderer: RTCVideoRenderer?
//     private weak var remoteRenderer: RTCVideoRenderer?
//
//     private let callService: CallService
//
//     init(callService: CallService) {
//         self.callService = callService
//     }
//
//     func attachLocal(renderer: RTCVideoRenderer) {
//         localRenderer = renderer
//         // Task {
//         //     await callService.bindLocalRenderer(renderer)
//         // }
//     }
//
//     func attachRemote(renderer: RTCVideoRenderer) {
//         remoteRenderer = renderer
//         // Task {
//         //     await callService.bindRemoteRenderer(renderer)
//         // }
//     }
//
//     func detachAll() {
//         let localRenderer = self.localRenderer
//         let remoteRenderer = self.remoteRenderer
//         self.localRenderer = nil
//         self.remoteRenderer = nil
//
//         // Task {
//         //     await callService.unbindLocalRenderer(localRenderer)
//         //     await callService.unbindRemoteRenderer(remoteRenderer)
//         // }
//     }
// }

// @MainActor
// final class VideoBridge {
//     private struct ViewEntry {
//         weak var view: CallVideoView?
//         var refCount: Int
//     }
//
//     private var views: [ViewID: ViewEntry] = [:]
//
//     func register(view: CallVideoView) {
//         let viewId = view.viewId
//         let entry = views[viewId] ?? ViewEntry(view: nil, refCount: 0)
//
//         views[viewId] = ViewEntry(view: view, refCount: entry.refCount + 1)
//     }
//
//     func unregister(viewId: ViewID) {
//         guard let entry = views[viewId] else { return }
//
//         let nextCount = entry.refCount - 1
//         if nextCount <= 0 {
//             views[viewId] = nil
//             return
//         }
//
//         views[viewId] = ViewEntry(view: entry.view, refCount: nextCount)
//     }
//
//     func attach(track: RTCVideoTrack, to viewId: ViewID) {
//         guard let entry = views[viewId] else { return }
//         guard let view = entry.view else { return }
//         let renderer = view.internalRenderer
//         track.add(renderer)
//     }
//
//     func detach(track: RTCVideoTrack, from viewId: ViewID) {
//         guard let entry = views[viewId] else { return }
//         guard let view = entry.view else { return }
//         let renderer = view.internalRenderer
//         track.remove(renderer)
//     }
// }
