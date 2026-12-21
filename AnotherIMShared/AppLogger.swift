import Foundation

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

struct AppLogger: Sendable {
    #if DEBUG
        private static let subsystem = "im.narayana.anotherim.ios"
    #endif

    /// The lowest level written: everything in a debug build, unless the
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
            return .error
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

    func isEnabled(_ level: AppLogLevel) -> Bool {
        #if DEBUG
            return level >= Self.minimumLevel
        #else
            return false
        #endif
    }

    func log(
        _ path: String,
        _ level: AppLogLevel,
        _ message: @autoclosure () -> String,
        _ metadata: @autoclosure () -> [String: String]? = nil,
        _ context: @autoclosure () -> (String, Any)? = nil
    ) {
        #if DEBUG
            guard level >= Self.minimumLevel else { return }
            let category = Self.category(path)
            let line = Self.line(
                message: message(),
                metadata: metadata() ?? [:],
                context: context()
            )
            let platformLogger = Logger(subsystem: Self.subsystem, category: category)

            switch level {
            case .trace:
                platformLogger.trace("\(line, privacy: .public)")

            case .debug:
                platformLogger.debug("\(line, privacy: .public)")

            case .info:
                platformLogger.info("\(line, privacy: .public)")

            case .warn:
                platformLogger.warning("\(line, privacy: .public)")

            case .error:
                platformLogger.error("\(line, privacy: .public)")
            }

            DebugLogStore.shared.append("[\(level.label)] [\(category)] \(line)")
        #endif
    }

    func exportLogURL() async throws -> URL? {
        #if DEBUG
            return try await DebugLogStore.shared.export()
        #else
            return nil
        #endif
    }

    func clearLogs() async throws {
        #if DEBUG
            try await DebugLogStore.shared.clear()
        #endif
    }

    /// Write out what is buffered: a process about to end (the notification
    /// extension) calls this.
    func flush() {
        #if DEBUG
            DebugLogStore.shared.flush()
        #endif
    }

    #if DEBUG
        private static func category(_ path: String) -> String {
            let category = path.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            return category.isEmpty ? "app" : category
        }

        private static func line(
            message: String,
            metadata: [String: String],
            context: (String, Any)?
        ) -> String {
            let message = oneLine(message)
            var fields = metadata
                .sorted { $0.key < $1.key }
                .map { "\(oneLine($0.key))=\(oneLine($0.value))" }

            if let context {
                fields.append("\(oneLine(context.0))=\(oneLine(String(describing: context.1)))")
            }

            return withoutAddressDetails(([message] + fields).joined(separator: " "))
        }

        private static func oneLine(_ value: String) -> String {
            value
                .replacingOccurrences(of: "\r", with: "\\r")
                .replacingOccurrences(of: "\n", with: "\\n")
        }
    #endif
}

#if DEBUG
    /// The diagnostics file. Lines are gathered and written at most once a
    /// second (or every 64 KiB) through one open handle, where every line
    /// used to open, seek and write the file on its own; at 2 MiB the file
    /// moves to `<name>.1.log`, replacing the one there, so the two together
    /// stay under 4 MiB and the export reads both.
    private final class DebugLogStore: @unchecked Sendable {
        static let shared = DebugLogStore()

        private static let flushDelay: DispatchTimeInterval = .seconds(1)
        private static let flushBytes = 64 * 1024
        private static let rotateBytes: UInt64 = 2 * 1024 * 1024

        private let queue = DispatchQueue(label: "im.narayana.anotherim.debug-log")
        private let fileManager = FileManager.default
        private let timestampFormatter: ISO8601DateFormatter
        private let process = Bundle.main.bundleIdentifier ?? "process"

        // Owned by `queue`.
        private var pending = Data()
        private var flushScheduled = false
        private var handle: FileHandle?
        private var fileSize: UInt64 = 0

        private init() {
            timestampFormatter = ISO8601DateFormatter()
            timestampFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            timestampFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        }

        func append(_ line: String) {
            let now = Date()
            queue.async {
                let timestamp = self.timestampFormatter.string(from: now)
                self.pending.append(contentsOf: Array("\(timestamp) [\(self.process)] \(line)\n".utf8))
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

        func flush() {
            queue.sync {
                writePending()
            }
        }

        func export() async throws -> URL? {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    self.writePending()
                    continuation.resume(with: Result { try self.exportNow() })
                }
            }
        }

        func clear() async throws {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    self.pending.removeAll()
                    self.closeHandle()
                    continuation.resume(with: Result { try self.clearNow() })
                }
            }
        }

        private func exportNow() throws -> URL? {
            let directoryURL = try logsDirectoryURL()
            let exportURL = directoryURL.appendingPathComponent("anotherim-diagnostics.log")
            let sourceURLs = try fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: nil
            ).filter {
                $0.pathExtension == "log" && $0 != exportURL
            }

            var lines: [String] = []
            for sourceURL in sourceURLs {
                guard let contents = try? String(contentsOf: sourceURL, encoding: .utf8) else { continue }
                lines.append(contentsOf: contents.split(separator: "\n").map(String.init))
            }

            guard !lines.isEmpty else { return nil }
            lines.sort()
            try "\(lines.joined(separator: "\n"))\n".write(
                to: exportURL,
                atomically: true,
                encoding: .utf8
            )
            try protectItem(at: exportURL)
            return exportURL
        }

        private func clearNow() throws {
            let directoryURL = try logsDirectoryURL()
            for itemURL in try fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: nil
            ) where itemURL.pathExtension == "log" {
                try fileManager.removeItem(at: itemURL)
            }
        }

        private func writePending() {
            guard !pending.isEmpty else { return }
            let data = pending
            pending.removeAll(keepingCapacity: true)
            do {
                let handle = try openHandle()
                try handle.write(contentsOf: data)
                fileSize += UInt64(data.count)
                if fileSize >= Self.rotateBytes {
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
            let fileURL = try processLogURL()
            if !fileManager.fileExists(atPath: fileURL.path) {
                _ = fileManager.createFile(atPath: fileURL.path, contents: nil)
                try protectItem(at: fileURL)
            }
            let opened = try FileHandle(forWritingTo: fileURL)
            fileSize = try opened.seekToEnd()
            handle = opened
            // A file from before the cap, which grew without one.
            if fileSize >= Self.rotateBytes {
                try rotate()
                return try openHandle()
            }
            return opened
        }

        private func closeHandle() {
            try? handle?.close()
            handle = nil
            fileSize = 0
        }

        private func rotate() throws {
            let oversized = fileSize > 2 * Self.rotateBytes
            closeHandle()
            let fileURL = try processLogURL()
            let previousURL = try logsDirectoryURL().appendingPathComponent("\(process).1.log")
            if fileManager.fileExists(atPath: previousURL.path) {
                try fileManager.removeItem(at: previousURL)
            }
            if oversized {
                try fileManager.removeItem(at: fileURL)
            } else {
                try fileManager.moveItem(at: fileURL, to: previousURL)
            }
        }

        private func processLogURL() throws -> URL {
            try logsDirectoryURL().appendingPathComponent("\(process).log")
        }

        private func logsDirectoryURL() throws -> URL {
            let directoryURL = try AppSharedPaths.applicationSupportURL()
                .appendingPathComponent("Logs", isDirectory: true)
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try protectItem(at: directoryURL)
            return directoryURL
        }

        private func protectItem(at url: URL) throws {
            try fileManager.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
        }
    }
#endif
