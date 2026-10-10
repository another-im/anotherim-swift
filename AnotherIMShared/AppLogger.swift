import Foundation

#if DEBUG
    import OSLog
#endif

enum AppLogLevel: Sendable {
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
}

struct AppLogger: Sendable {
    #if DEBUG
        private static let subsystem = "im.narayana.anotherim.ios"
    #endif

    func log(
        _ path: String,
        _ level: AppLogLevel,
        _ message: @autoclosure () -> String,
        _ metadata: @autoclosure () -> [String: String]? = nil,
        _ context: @autoclosure () -> (String, Any)? = nil
    ) {
        #if DEBUG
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

            guard !fields.isEmpty else { return message }
            return "\(message) \(fields.joined(separator: " "))"
        }

        private static func oneLine(_ value: String) -> String {
            value
                .replacingOccurrences(of: "\r", with: "\\r")
                .replacingOccurrences(of: "\n", with: "\\n")
        }
    #endif
}

#if DEBUG
    private final class DebugLogStore: @unchecked Sendable {
        static let shared = DebugLogStore()

        private let queue = DispatchQueue(label: "im.narayana.anotherim.debug-log")
        private let fileManager = FileManager.default
        private let timestampFormatter: ISO8601DateFormatter

        private init() {
            timestampFormatter = ISO8601DateFormatter()
            timestampFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            timestampFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        }

        func append(_ line: String) {
            queue.async {
                _ = try? self.appendNow(line)
            }
        }

        func flush() {
            queue.sync {}
        }

        func export() async throws -> URL? {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(with: Result { try self.exportNow() })
                }
            }
        }

        func clear() async throws {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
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

        private func appendNow(_ line: String) throws {
            let fileURL = try processLogURL()
            if !fileManager.fileExists(atPath: fileURL.path) {
                _ = fileManager.createFile(atPath: fileURL.path, contents: nil)
                try protectItem(at: fileURL)
            }

            let timestamp = timestampFormatter.string(from: Date())
            let process = Bundle.main.bundleIdentifier ?? "process"
            guard let data = "\(timestamp) [\(process)] \(line)\n".data(using: .utf8) else { return }

            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        }

        private func processLogURL() throws -> URL {
            let identifier = Bundle.main.bundleIdentifier ?? "process"
            return try logsDirectoryURL().appendingPathComponent("\(identifier).log")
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
