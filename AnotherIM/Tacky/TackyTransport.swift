import Foundation
#if canImport(CTacky)
    import CTacky
#endif

/// What carries frames between the app and a backend: the linked library
/// (`LibraryTransport`, the three C functions of `tacky.h`) in the app, and
/// `FakeTransport` under XCTest, the Swift twin of another-im-js's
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
    case unavailable
    case createFailed
    case alreadyStarted
    case interiorNul

    var errorDescription: String? {
        switch self {
        case .unavailable: return "The backend library is not linked into this build."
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

#if canImport(CTacky)
    private let libraryEmit: tacky_emit_fn = { userData, json, length in
        guard let userData, let json else { return }
        let sink = Unmanaged<EmitSink>.fromOpaque(userData).takeUnretainedValue()
        let buffer = UnsafeRawBufferPointer(start: json, count: length)
        // The header guarantees `len` readable bytes for the duration of the
        // call; the copy is complete before it returns.
        guard let text = String(bytes: buffer, encoding: .utf8) else { return }
        sink.deliver(text)
    }
#endif

/// `tacky.h` in process: `tacky_create` with the backend's arguments,
/// `tacky_send` per frame, `tacky_destroy` at the end.
final class LibraryTransport: TackyTransport, @unchecked Sendable {
    private let arguments: [String]
    private let lock = NSLock()
    #if canImport(CTacky)
        private var handle: OpaquePointer?
    #endif
    private var sink: Unmanaged<EmitSink>?

    init(arguments: [String]) {
        self.arguments = arguments
    }

    deinit {
        stop()
    }

    func start(sink deliver: @escaping @Sendable (String) -> Void) throws {
        #if canImport(CTacky)
            lock.lock()
            defer { lock.unlock() }
            guard handle == nil else { throw TackyTransportError.alreadyStarted }
            for argument in arguments where argument.utf8.contains(0) {
                throw TackyTransportError.interiorNul
            }
            let sink = Unmanaged.passRetained(EmitSink(deliver))
            // A NULL-terminated argv of C strings, alive for the call: the
            // library copies what it keeps.
            var cStrings: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
            cStrings.append(nil)
            defer { cStrings.forEach { free($0) } }
            let created = cStrings.withUnsafeBufferPointer { buffer -> OpaquePointer? in
                buffer.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buffer.count) { argv in
                    tacky_create(argv, libraryEmit, sink.toOpaque())
                }
            }
            guard let created else {
                sink.release()
                throw TackyTransportError.createFailed
            }
            handle = created
            self.sink = sink
        #else
            _ = deliver
            throw TackyTransportError.unavailable
        #endif
    }

    func send(_ frame: String) {
        #if canImport(CTacky)
            lock.lock()
            let handle = self.handle
            lock.unlock()
            guard let handle, !frame.utf8.contains(0) else { return }
            var bytes = Array(frame.utf8)
            bytes.withUnsafeMutableBufferPointer { buffer in
                buffer.baseAddress!.withMemoryRebound(to: CChar.self, capacity: buffer.count) { pointer in
                    tacky_send(handle, pointer, buffer.count)
                }
            }
        #endif
    }

    func stop() {
        #if canImport(CTacky)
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
        #endif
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
            token: parsed.arrayValue.count > 3 ? parsed[3] : nil,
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
