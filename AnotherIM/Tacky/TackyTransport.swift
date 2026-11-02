import CTacky
import Foundation

/// What carries frames between the app and a backend: the linked library
/// (`LibraryTransport`, the three C functions of `tacky.h`) in the app, and
/// `FakeTransport` under XCTest, the Swift twin of anotherim-web's
/// `test/fake-transport.ts` -- frames out, events in.
///
/// Every transport delivers frames through one sink, on any thread, one
/// frame per call, and never re-enters the caller from inside `send`.
protocol TackyTransport: AnyObject, Sendable {
    /// Start delivering frames to `sink`. Throws when the backend cannot be
    /// brought up at all (allocation, thread spawn).
    func start(sink: @escaping @Sendable (String) -> Void) throws
    /// Queue one frame; safe from any thread, returns at once.
    func send(_ frame: String)
    /// Tear down; no frame reaches the sink after this returns.
    func stop()
}

enum TackyTransportError: Error, Equatable, LocalizedError {
    case createFailed
    case alreadyStarted
    case interiorNul

    var errorDescription: String? {
        switch self {
        case .createFailed: return "The backend could not be started (tacky_create failed)."
        case .alreadyStarted: return "The backend is already running."
        case .interiorNul: return "A frame held a NUL byte."
        }
    }
}

// MARK: - The library

/// The frames' sink as C sees it: one retained object whose pointer is the
/// `ud` of `tacky_create`. It holds the closure and nothing else, so the
/// emit callback (backend thread) copies the bytes, calls the closure and
/// returns -- never blocking, never re-entering the library
/// (TACKY-MIGRATION.md §2, `src-tauri/src/lib.rs`).
private final class EmitSink: Sendable {
    let deliver: @Sendable (String) -> Void

    init(_ deliver: @escaping @Sendable (String) -> Void) {
        self.deliver = deliver
    }
}

/// `tacky.h` in process: `tacky_create` with the backend's arguments,
/// `tacky_send` per frame, `tacky_destroy` at the end.
final class LibraryTransport: TackyTransport, @unchecked Sendable {
    private let arguments: [String]
    /// Guards `handle` and `sink`, and is held across `tacky_send`: a `stop`
    /// on another thread must not free the handle under a send in progress.
    /// `tacky_send` only queues, so the hold is short; the emit callback never
    /// takes this lock, so `tacky_destroy` (which joins the backend thread)
    /// runs outside it without a deadlock.
    private let lock = NSLock()
    private var handle: OpaquePointer?
    private var sink: Unmanaged<EmitSink>?

    init(arguments: [String]) {
        self.arguments = arguments
    }

    deinit {
        stop()
    }

    func start(sink deliver: @escaping @Sendable (String) -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        guard handle == nil else { throw TackyTransportError.alreadyStarted }
        for argument in arguments where argument.utf8.contains(0) {
            throw TackyTransportError.interiorNul
        }
        let sink = Unmanaged.passRetained(EmitSink(deliver))
        // A NULL-terminated argv of C strings, alive for the call: the
        // library copies what it keeps.
        let owned = arguments.map { strdup($0) }
        defer { owned.forEach { free($0) } }
        let argv: [UnsafePointer<CChar>?] = owned.map { $0.map { UnsafePointer($0) } } + [nil]
        let created = argv.withUnsafeBufferPointer { buffer in
            // A closure literal that captures nothing converts to the C
            // function pointer. The header guarantees `len` readable bytes for
            // the duration of the call; the copy is complete before it returns.
            // Invalid UTF-8 is repaired rather than dropped: a dropped reply
            // would leave its request waiting out the timeout.
            tacky_create(buffer.baseAddress, { userData, json, length in
                guard let userData, let json else { return }
                let emitSink = Unmanaged<EmitSink>.fromOpaque(userData).takeUnretainedValue()
                let bytes = UnsafeRawBufferPointer(start: json, count: length)
                emitSink.deliver(String(decoding: bytes, as: UTF8.self))
            }, sink.toOpaque())
        }
        guard let created else {
            sink.release()
            throw TackyTransportError.createFailed
        }
        handle = created
        self.sink = sink
    }

    func send(_ frame: String) {
        guard !frame.utf8.contains(0) else { return }
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { return }
        frame.withCString { pointer in
            tacky_send(handle, pointer, strlen(pointer))
        }
    }

    func stop() {
        lock.lock()
        let handle = self.handle
        let sink = self.sink
        self.handle = nil
        self.sink = nil
        lock.unlock()
        guard let handle else { return }
        // destroy joins the backend thread, so no callback is in flight
        // afterwards and the sink is ours to release again.
        tacky_destroy(handle)
        sink?.release()
    }
}
