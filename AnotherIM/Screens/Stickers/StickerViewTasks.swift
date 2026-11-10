import Foundation

/// The actions a sticker screen started from a button (an import, a
/// removal, a save), held so they end with the screen: `cancelAll` on its
/// disappearance cancels what is still waiting, and a cancelled one says
/// nothing (`run` skips `onError`). libtacky has the request already; the
/// list follows on `<PacksChanged>` whoever is still looking.
@MainActor
final class StickerViewTasks {
    private var tasks: [UUID: Task<Void, Never>] = [:]

    /// Run `body`; a failure, unless cancelled, goes to `onError`.
    func run(
        _ body: @escaping @MainActor () async throws -> Void,
        onError: @escaping @MainActor (Error) -> Void
    ) {
        let id = UUID()
        tasks[id] = Task { [weak self] in
            do {
                try await body()
            } catch {
                if !Task.isCancelled, !(error is CancellationError) { onError(error) }
            }
            self?.tasks[id] = nil
        }
    }

    func cancelAll() {
        for task in tasks.values {
            task.cancel()
        }
        tasks = [:]
    }
}
