import Foundation

actor AttachmentTaskCoalescer<Key: Hashable & Sendable, Value: Sendable> {
    private struct Entry {
        let id: UUID
        let maximumByteCount: Int64
        let task: Task<Value, Error>
    }

    private var entries: [Key: Entry] = [:]

    func value(
        for key: Key,
        maximumByteCount: Int64,
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        while true {
            if let entry = entries[key] {
                do {
                    return try await entry.task.value
                } catch where maximumByteCount > entry.maximumByteCount {
                    if entries[key]?.id == entry.id {
                        entries.removeValue(forKey: key)
                    }
                    continue
                }
            }

            let id = UUID()
            let task = Task {
                try await operation()
            }
            entries[key] = Entry(
                id: id,
                maximumByteCount: maximumByteCount,
                task: task
            )
            do {
                let value = try await task.value
                if entries[key]?.id == id {
                    entries.removeValue(forKey: key)
                }
                return value
            } catch {
                if entries[key]?.id == id {
                    entries.removeValue(forKey: key)
                }
                throw error
            }
        }
    }

    func cancel(where predicate: @Sendable (Key) -> Bool) async {
        let keys = entries.keys.filter(predicate)
        let tasks = keys.compactMap { entries.removeValue(forKey: $0)?.task }
        for task in tasks {
            task.cancel()
        }
        for task in tasks {
            _ = try? await task.value
        }
    }

    func cancelAll() async {
        let tasks = entries.values.map(\.task)
        entries.removeAll()
        for task in tasks {
            task.cancel()
        }
        for task in tasks {
            _ = try? await task.value
        }
    }
}
