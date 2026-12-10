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
/// `tacky_send` per frame, `tacky_destroy_wait` at the end.
final class LibraryTransport: TackyTransport, @unchecked Sendable {
    /// The C ABI this app is built against (`TACKY_ABI_VERSION`, libtacky
    /// 1.3): the framing of the three calls and the emit callback. A
    /// library of another ABI is a build error, never a runtime surprise:
    /// the package is linked statically from the pinned submodule.
    static let abiVersion = 1
    static let headerABIVersion = Int(TACKY_ABI_VERSION)

    /// How long a stop waits for the backend to finish (its destructor, a
    /// store commit among it) before the library leaves it running with its
    /// callback disarmed (tacky.h, `tacky_destroy_wait`; 1.3's
    /// `tacky_destroy` waits two seconds only). Generous, as the header
    /// asks of a host whose store must be committed.
    static let destroyBoundMilliseconds: UInt32 = 15_000

    /// The end-to-end protocols the linked library was built with
    /// (`tacky_protocols`, `TACKY_PROTOCOL_*`): callable from any thread,
    /// with or without a handle.
    static var builtProtocols: UInt32 {
        tacky_protocols()
    }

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
                // The repair is wanted here, which the failable initializer would not give.
                // swiftlint:disable:next optional_data_string_conversion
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
        // The handle is out of `send`'s reach now (nil under the lock), so
        // nothing else touches it. `tacky_destroy_wait` returns with no
        // callback running and none to come, even when it gives up on a
        // backend still finishing (that one is leaked by the library with
        // its callback disarmed), so the sink is ours to release after it,
        // and only after it. It can wait up to the bound: never on the main
        // thread, where it would hang the interface.
        let bound = Self.destroyBoundMilliseconds
        let teardown = {
            tacky_destroy_wait(handle, bound)
            sink?.release()
        }
        if Thread.isMainThread {
            DispatchQueue.global(qos: .userInitiated).async(execute: teardown)
        } else {
            teardown()
        }
    }
}

// MARK: - The fake

/// A transport with nothing behind it: the frames the app sends are kept for
/// a test to read, and the test plays replies and events back with
/// `answer`, `fail` and `emit`. Used by `TackyBackend` under XCTest.
final class FakeTransport: TackyTransport, @unchecked Sendable {
    struct SentFrame: Equatable, Sendable {
        let module: String
        let method: String
        let args: JSONValue
        /// `nil` for a notify.
        let token: JSONValue?
        let raw: String
    }

    private let lock = NSLock()
    private var sink: (@Sendable (String) -> Void)?
    private var frames: [SentFrame] = []
    private var raw: [String] = []
    /// Called on every send, for a test that answers as the frame arrives.
    var onSend: (@Sendable (SentFrame) -> Void)?

    init() {}

    func start(sink: @escaping @Sendable (String) -> Void) throws {
        lock.lock()
        self.sink = sink
        lock.unlock()
    }

    func send(_ frame: String) {
        let parsed = (try? JSONValue.parse(frame)) ?? .null
        let sent = SentFrame(
            module: parsed[0].stringValue,
            method: parsed[1].stringValue,
            args: parsed[2],
            token: parsed.arrayValue.count > 3 ? Optional(parsed[3]) : nil,
            raw: frame
        )
        lock.lock()
        frames.append(sent)
        raw.append(frame)
        let onSend = self.onSend
        lock.unlock()
        onSend?(sent)
    }

    func stop() {
        lock.lock()
        sink = nil
        lock.unlock()
    }

    /// Every frame sent so far, oldest first.
    var sent: [SentFrame] {
        lock.lock()
        defer { lock.unlock() }
        return frames
    }

    /// The frames of one method, oldest first.
    func calls(_ module: String, _ method: String) -> [SentFrame] {
        sent.filter { $0.module == module && $0.method == method }
    }

    /// The newest request of one method, if any was sent.
    func last(_ module: String, _ method: String) -> SentFrame? {
        calls(module, method).last
    }

    func clear() {
        lock.lock()
        frames.removeAll()
        raw.removeAll()
        lock.unlock()
    }

    /// Deliver a raw frame as the backend would.
    func deliver(_ frame: String) {
        lock.lock()
        let sink = self.sink
        lock.unlock()
        sink?(frame)
    }

    /// Answer a request.
    func answer(_ token: JSONValue, _ data: JSONValue) {
        deliver(JSONValue.array([.string("result"), token, data]).serialized())
    }

    /// Refuse a request.
    func fail(_ token: JSONValue, _ message: String) {
        deliver(JSONValue.array([.string("error"), token, .string(message)]).serialized())
    }

    /// Emit an event; `name` bare or bracketed, as the backend spells it.
    func emit(_ module: String, _ name: String, _ args: TackyArgs = [:]) {
        deliver(JSONValue.array([.string("event"), .string(module), .string(name), .object(args)]).serialized())
    }
}
