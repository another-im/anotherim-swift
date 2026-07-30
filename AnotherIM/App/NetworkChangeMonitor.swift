import Foundation
import Network

final class NetworkChangeMonitor: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "im.narayana.anotherim.network-monitor")
    private let onChange: @Sendable () -> Void
    private var receivedInitialPath = false

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        monitor.pathUpdateHandler = { [weak self] _ in
            self?.pathDidChange()
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }

    private func pathDidChange() {
        guard receivedInitialPath else {
            receivedInitialPath = true
            return
        }
        onChange()
    }
}
