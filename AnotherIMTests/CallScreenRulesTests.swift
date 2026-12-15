import AVFoundation
import Foundation
import SwiftUI
import XCTest
@testable import AnotherIM

/// The call screen's rules that need no media: the self-view's mirror.
@MainActor
final class CallScreenRulesTests: XCTestCase {
    // MARK: - The self-view's mirror

    func testTheSelfViewIsAMirrorUnlessTheCameraIsTheBackOne() {
        XCTAssertTrue(WebRTCCameraState.mirrors(.front))
        XCTAssertTrue(WebRTCCameraState.mirrors(.unspecified))
        XCTAssertFalse(WebRTCCameraState.mirrors(.back))
        var camera = WebRTCCameraState()
        camera.toggle()
        XCTAssertEqual(camera.position, .back)
        camera.reset()
        XCTAssertEqual(camera.position, .front)
    }
}
