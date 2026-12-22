import Foundation
import Synchronization

#if DEBUG
    import OSLog
#endif

enum AppLogLevel: Int, Comparable, Sendable {
    case trace
    case debug
    case info
    case warn
    case error

    var label: String {
        switch self {
        case .trace:
            "TRACE"

        case .debug:
            "DEBUG"

        case .info:
            "INFO"

        case .warn:
            "WARN"

        case .error:
            "ERROR"
        }
    }

    static func < (lhs: AppLogLevel, rhs: AppLogLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// The app's own log, written to a file only while Collect logs is on (Settings > Debug); a debug build also tells
/// the system's console. Lines name accounts, chats and calls, never what was said: a backend frame is its method and
/// token, an error its kind (`code`), an address its scheme and host
struct AppLogger: Sendable {
    #if DEBUG
        private static let subsystem = "im.narayana.anotherim.ios"
    #endif

    var store = AppLogStore.shared

    /// The lowest level written: everything, unless a debug build's
    /// `AnotherIMLogLevel` default (`debug`, `info`, `warn`, `error`; a
    /// launch argument `-AnotherIMLogLevel info` sets it) says otherwise.
    /// A message below it is never built.
    static let minimumLevel: AppLogLevel = {
        #if DEBUG
            switch UserDefaults.standard.string(forKey: "AnotherIMLogLevel")?.lowercased() {
            case "debug": return .debug
            case "info": return .info
            case "warn": return .warn
            case "error": return .error
            default: return .trace
            }
        #else
            return .trace
        #endif
    }()

    /// Every address in `text` by its scheme and host only: a path, a query or a TURN server's `user:pass@` is a
    /// key or a credential as often as not
    static func withoutAddressDetails(_ text: String) -> String {
        guard text.contains(":") else { return text }
        return text
            .replacingOccurrences(
                of: #"([A-Za-z][A-Za-z0-9+.-]*://)(?:[^@/?#\s"]*@)?([^/?#\s"'<>()]*)[^\s"'<>()]*"#, with: "$1$2", options: .regularExpression
            )
            .replacingOccurrences(
                of: #"\b((?:turn|stun)s?:)(?!//)(?:[^@\s"]*@)?(\[[0-9A-Fa-f:.]+\]|[^:?\s"'<>()]+)[^\s"'<>()]*"#, with: "$1$2", options: .regularExpression
            )
            .replacingOccurrences(of: #"\bxmpp:(?!//)[^\s"'<>()]+"#, with: "xmpp:…", options: .regularExpression)
    }

    /// An error by its kind: its words may quote a message, a file's name or a credential
    static func code(_ error: any Error) -> String {
        let kind = Mirror(reflecting: error).children.first { $0.label == "kind" }?.value
        if let name = caseName(error) ?? kind.flatMap(caseName) {
            return "\(type(of: error)).\(name)"
        }
        let error = error as NSError
        return ([error] + error.underlyingErrors.map { $0 as NSError }).map { "\($0.domain) \($0.code)" }.joined(separator: " < ")
    }

    /// An enum's case without what it carries
    private static func caseName(_ value: Any) -> String? {
        let mirror = Mirror(reflecting: value)
        return mirror.displayStyle == .enum ? mirror.children.first?.label ?? "\(value)" : nil
    }

    /// A reason in one protocol word (`busy`, `remote-server-timeout`); anything longer is someone's sentence
    static func word(_ reason: String) -> String {
        reason.range(of: "^[A-Za-z0-9_-]{0,40}$", options: .regularExpression) == nil ? "…" : reason
    }

    func isEnabled(_ level: AppLogLevel) -> Bool {
        #if DEBUG
            return level >= Self.minimumLevel
        #else
            return store.isOn
        #endif
    }

    func log(
        _ path: String,
        _ level: AppLogLevel,
        _ message: @autoclosure () -> String,
        _ metadata: @autoclosure () -> [String: String]? = nil,
        error: @autoclosure () -> (any Error)? = nil
    ) {
        guard isEnabled(level) else { return }
        let category = Self.category(path)
        var fields = metadata() ?? [:]
        if let error = error() { fields["error"] = Self.code(error) }
        let line = Self.line(message: message(), metadata: fields)
        #if DEBUG
            let platformLogger = Logger(subsystem: Self.subsystem, category: category)
            switch level {
            case .trace: platformLogger.trace("\(line, privacy: .public)")
            case .debug: platformLogger.debug("\(line, privacy: .public)")
            case .info: platformLogger.info("\(line, privacy: .public)")
            case .warn: platformLogger.warning("\(line, privacy: .public)")
            case .error: platformLogger.error("\(line, privacy: .public)")
            }
        #endif
        store.append("[\(level.label)] [\(category)] \(line)")
    }

    private static func category(_ path: String) -> String {
        let category = path.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return category.isEmpty ? "app" : category
    }

    private static func line(message: String, metadata: [String: String]) -> String {
        let fields = metadata
            .sorted { $0.key < $1.key }
            .map { "\(oneLine($0.key))=\(oneLine($0.value))" }
        return withoutAddressDetails(([oneLine(message)] + fields).joined(separator: " "))
    }

    private static func oneLine(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
    }
}

/// The collected log: the app and its notification extension each write a file of their own in one directory of the
/// app group, whose `collecting` file is the switch both read. Lines are gathered and written at most once a second
/// (or every 64 KiB) through one open handle; at 3 MiB a file moves to `<name>.1.log`, replacing the one there, so
/// the four stay under 12 MiB
final class AppLogStore: @unchecked Sendable {
    static let shared = AppLogStore { try AppSharedPaths.applicationSupportURL().appendingPathComponent("Logs", isDirectory: true) }

    private static let switchName = "collecting"
    private static let flushDelay: DispatchTimeInterval = .seconds(1)
    private static let flushBytes = 64 * 1024

    private let queue = DispatchQueue(label: "im.narayana.anotherim.log")
    private let fileManager = FileManager.default
    private let directory: @Sendable () throws -> URL
    private let process: String
    private let rotateBytes: UInt64
    private let collecting = Atomic(false)

    // Owned by `queue`.
    private let timestampFormatter = ISO8601DateFormatter()
    private var pending = Data()
    private var flushScheduled = false
    private var handle: FileHandle?
    private var fileSize: UInt64 = 0

    init(
        process: String = Bundle.main.bundleIdentifier ?? "process",
        rotateBytes: UInt64 = 3 * 1024 * 1024,
        directory: @escaping @Sendable () throws -> URL
    ) {
        self.process = process
        self.rotateBytes = rotateBytes
        self.directory = directory
        timestampFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        timestampFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        readSwitch()
    }

    var isOn: Bool {
        collecting.load(ordering: .relaxed)
    }

    /// The switch as the app left it: the extension may outlive a change of it
    func readSwitch() {
        collecting.store(isSwitchOn, ordering: .relaxed)
    }

    private var isSwitchOn: Bool {
        (try? directory()).map { fileManager.fileExists(atPath: $0.appendingPathComponent(Self.switchName).path) } ?? false
    }

    /// Either way every file goes: off leaves nothing behind, on begins afresh
    func setOn(_ on: Bool) async throws {
        try await onQueue {
            self.collecting.store(false, ordering: .relaxed)
            self.dropPending()
            let directory = try self.directory()
            if self.fileManager.fileExists(atPath: directory.path) {
                try self.fileManager.removeItem(at: directory)
            }
            guard on else { return }
            try self.fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try self.protectItem(at: directory)
            try AppSharedPaths.excludeFromBackup(directory)
            try Data().write(to: directory.appendingPathComponent(Self.switchName))
            self.collecting.store(true, ordering: .relaxed)
        }
    }

    func append(_ line: @autoclosure () -> String) {
        guard isOn else { return }
        let line = line()
        let now = Date()
        queue.async {
            guard self.isOn else { return }
            self.pending.append(contentsOf: "\(self.timestampFormatter.string(from: now)) [\(self.process)] \(line)\n".utf8)
            if self.pending.count >= Self.flushBytes {
                self.writePending()
            } else if !self.flushScheduled {
                self.flushScheduled = true
                self.queue.asyncAfter(deadline: .now() + Self.flushDelay) {
                    self.flushScheduled = false
                    self.writePending()
                }
            }
        }
    }

    /// Write out what is buffered and let the file go: the extension's process may end, or outlive the file
    func flush() {
        guard isOn else { return }
        queue.sync {
            writePending()
            closeHandle()
        }
    }

    /// Every process's lines in one file, by time; nil when there are none
    func export() async throws -> URL? {
        try await onQueue {
            self.writePending()
            return try self.exportNow()
        }
    }

    /// The files go, the switch stays
    func clear() async throws {
        try await onQueue {
            self.dropPending()
            for url in try self.logFiles() {
                try self.fileManager.removeItem(at: url)
            }
        }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }

    private func logFiles() throws -> [URL] {
        let directory = try directory()
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        return try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter { $0.pathExtension == "log" }
    }

    private func exportNow() throws -> URL? {
        let exportURL = try directory().appendingPathComponent("anotherim-diagnostics.log")
        var lines: [Substring] = []
        for url in try logFiles() where url.lastPathComponent != exportURL.lastPathComponent {
            guard let contents = try? String(contentsOf: url, encoding: .utf8) else { continue }
            lines += contents.split(separator: "\n")
        }
        guard !lines.isEmpty else { return nil }
        lines.sort()
        try "\(lines.joined(separator: "\n"))\n".write(to: exportURL, atomically: true, encoding: .utf8)
        try protectItem(at: exportURL)
        return exportURL
    }

    private func dropPending() {
        pending.removeAll()
        closeHandle()
    }

    private func writePending() {
        guard !pending.isEmpty else { return }
        let data = pending
        pending.removeAll(keepingCapacity: true)
        do {
            let handle = try openHandle()
            try handle.write(contentsOf: data)
            fileSize += UInt64(data.count)
            if fileSize >= rotateBytes {
                try rotate()
            }
        } catch {
            // A file that cannot be written (the device locked before
            // first unlock, a full disk) is tried again with the next lines.
            closeHandle()
        }
    }

    private func openHandle() throws -> FileHandle {
        if let handle { return handle }
        // turned off by the other process
        guard isSwitchOn else { throw CocoaError(.fileNoSuchFile) }
        let fileURL = try processLogURL()
        if !fileManager.fileExists(atPath: fileURL.path) {
            _ = fileManager.createFile(atPath: fileURL.path, contents: nil)
            try protectItem(at: fileURL)
        }
        let opened = try FileHandle(forWritingTo: fileURL)
        fileSize = try opened.seekToEnd()
        handle = opened
        return opened
    }

    private func closeHandle() {
        try? handle?.close()
        handle = nil
        fileSize = 0
    }

    private func rotate() throws {
        closeHandle()
        let previousURL = try directory().appendingPathComponent("\(process).1.log")
        if fileManager.fileExists(atPath: previousURL.path) {
            try fileManager.removeItem(at: previousURL)
        }
        try fileManager.moveItem(at: processLogURL(), to: previousURL)
    }

    private func processLogURL() throws -> URL {
        try directory().appendingPathComponent("\(process).log")
    }

    private func protectItem(at url: URL) throws {
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }
}
