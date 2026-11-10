import AVFoundation
import Foundation
import XCTest
@testable import AnotherIM

/// The hold-to-record gesture's state machine (VoiceRecorder.swift, web's
/// `views/composer.ts`): press records, slide up locks, slide left cancels,
/// release sends, a tap teaches; the permission asked on the first press.
/// The microphone is a fake: the simulator has none to press.
@MainActor
final class VoiceRecorderTests: XCTestCase {
    private final class FakeCapture: VoiceCapture {
        var started: [URL] = []
        var stops = 0
        var failure: (any Error)?

        func start(writingTo url: URL) throws {
            if let failure { throw failure }
            started.append(url)
            try Data("m4a".utf8).write(to: url)
        }

        func stop() {
            stops += 1
        }
    }

    private struct FakeAccess: MicrophoneAccess {
        var status: AVAudioApplication.recordPermission
        var answer = true

        func request() async -> Bool {
            answer
        }
    }

    private var directory = FileManager.default.temporaryDirectory
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var sent: [(URL, Int64)] = []

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceRecorderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        sent = []
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeRecorder(
        _ capture: FakeCapture,
        access: FakeAccess = FakeAccess(status: .granted)
    ) -> VoiceRecorder {
        let recorder = VoiceRecorder(capture: capture, access: access, now: { [unowned self] in clock }, directory: directory)
        recorder.onRecorded = { [unowned self] url, milliseconds in sent.append((url, milliseconds)) }
        return recorder
    }

    func testPressRecordsAnM4AAndReleaseSendsItWithItsLength() throws {
        let capture = FakeCapture()
        let recorder = makeRecorder(capture)

        recorder.press()
        XCTAssertEqual(recorder.phase, .recording(locked: false))
        let url = try XCTUnwrap(capture.started.first)
        XCTAssertEqual(url.pathExtension, "m4a")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, directory.standardizedFileURL)

        clock += 2.5
        recorder.release()
        XCTAssertEqual(recorder.phase, .idle)
        XCTAssertEqual(capture.stops, 1)
        XCTAssertEqual(sent.map(\.0), [url])
        XCTAssertEqual(sent.map(\.1), [2500])
        // The file is the sender's now: it is not deleted here.
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testATapRecordsNothingAndSaysHowToRecord() throws {
        let capture = FakeCapture()
        let recorder = makeRecorder(capture)

        recorder.press()
        let url = try XCTUnwrap(capture.started.first)
        clock += 0.2
        recorder.release()

        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(recorder.phase, .idle)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(recorder.notice, VoiceRecorder.holdHint)
    }

    func testSlidingUpLocksAndTheReleaseThenWaitsForSend() {
        let capture = FakeCapture()
        let recorder = makeRecorder(capture)

        recorder.press()
        recorder.drag(CGSize(width: 0, height: -20))
        XCTAssertEqual(recorder.phase, .recording(locked: false))
        XCTAssertEqual(recorder.lift, 20 / VoiceRecorder.lockDistance, accuracy: 0.001)

        recorder.drag(CGSize(width: -10, height: -VoiceRecorder.lockDistance))
        XCTAssertEqual(recorder.phase, .recording(locked: true))
        XCTAssertTrue(recorder.isLocked)

        // The finger that locked it lifts: nothing goes.
        clock += 3
        recorder.release()
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(recorder.phase, .recording(locked: true))

        // Locked, a slide no longer cancels; Send (the next press) sends.
        recorder.drag(CGSize(width: -200, height: 0))
        XCTAssertTrue(recorder.isLocked)
        clock += 1
        recorder.press()
        XCTAssertEqual(sent.map(\.1), [4000])
        XCTAssertEqual(recorder.phase, .idle)
    }

    func testSlidingLeftCancelsAndDeletesTheFile() throws {
        let capture = FakeCapture()
        let recorder = makeRecorder(capture)

        recorder.press()
        let url = try XCTUnwrap(capture.started.first)
        clock += 3
        recorder.drag(CGSize(width: -VoiceRecorder.cancelDistance, height: -10))

        XCTAssertEqual(recorder.phase, .idle)
        XCTAssertEqual(capture.stops, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        // The finger lifting after the cancel sends nothing.
        recorder.release()
        XCTAssertTrue(sent.isEmpty)
        XCTAssertNil(recorder.notice)
    }

    func testTheBinAndALostTouchThrowTheNoteAway() {
        let capture = FakeCapture()
        let recorder = makeRecorder(capture)

        recorder.press()
        clock += 3
        recorder.abandonPress()
        XCTAssertEqual(recorder.phase, .idle)

        recorder.press()
        recorder.drag(CGSize(width: 0, height: -100))
        clock += 3
        // A lost touch leaves a locked note alone; the bin deletes it.
        recorder.abandonPress()
        XCTAssertTrue(recorder.isLocked)
        recorder.cancel()
        XCTAssertEqual(recorder.phase, .idle)
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(capture.stops, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testHandsFreeStartsLockedAndTheNextActivationSends() {
        let capture = FakeCapture()
        let recorder = makeRecorder(capture)

        recorder.toggleHandsFree()
        XCTAssertEqual(recorder.phase, .recording(locked: true))
        clock += 1
        recorder.toggleHandsFree()
        XCTAssertEqual(sent.map(\.1), [1000])
    }

    func testTheFirstPressAsksForTheMicrophoneAndRecordsNothing() async {
        let capture = FakeCapture()
        let recorder = makeRecorder(capture, access: FakeAccess(status: .undetermined, answer: true))

        recorder.press()
        XCTAssertEqual(recorder.phase, .asking)
        // The prompt took the touch away; its release changes nothing.
        recorder.release()
        recorder.abandonPress()
        XCTAssertEqual(recorder.phase, .asking)

        await waitUntil { await MainActor.run { recorder.phase == .idle } }
        XCTAssertTrue(capture.started.isEmpty)
        XCTAssertEqual(recorder.notice, VoiceRecorder.holdHint)
    }

    func testARefusedMicrophoneSaysWhere() async {
        let capture = FakeCapture()
        let asked = makeRecorder(capture, access: FakeAccess(status: .undetermined, answer: false))
        asked.press()
        await waitUntil { await MainActor.run { asked.phase == .idle } }
        XCTAssertEqual(asked.notice, VoiceRecorder.deniedText)

        let denied = makeRecorder(capture, access: FakeAccess(status: .denied))
        denied.press()
        XCTAssertEqual(denied.phase, .idle)
        XCTAssertEqual(denied.notice, VoiceRecorder.deniedText)
        XCTAssertTrue(capture.started.isEmpty)
    }

    func testNothingIsRecordedDuringACallOrWhenTheMicrophoneFails() {
        let capture = FakeCapture()
        let recorder = makeRecorder(capture)
        recorder.isInCall = { true }
        recorder.press()
        XCTAssertEqual(recorder.phase, .idle)
        XCTAssertNotNil(recorder.notice)
        XCTAssertTrue(capture.started.isEmpty)

        recorder.isInCall = { false }
        capture.failure = CocoaError(.fileWriteUnknown)
        recorder.press()
        XCTAssertEqual(recorder.phase, .idle)
        XCTAssertNotNil(recorder.notice)
        XCTAssertNotEqual(recorder.notice, VoiceRecorder.holdHint)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testTheBarCountsMinutesAndSeconds() {
        let start = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(VoiceRecordingBar.elapsed(since: start, now: start.addingTimeInterval(5.7)), "0:05")
        XCTAssertEqual(VoiceRecordingBar.elapsed(since: start, now: start.addingTimeInterval(125)), "2:05")
        XCTAssertEqual(VoiceRecordingBar.elapsed(since: nil, now: start), "0:00")
    }
}
