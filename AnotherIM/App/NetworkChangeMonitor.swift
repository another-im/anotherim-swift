import Foundation
import Network

struct NetworkPathState: Equatable, CustomStringConvertible, Sendable {
    enum Status: String, Sendable {
        case satisfied
        case unsatisfied
        case requiresConnection = "requires-connection"
        case unknown
    }

    static let wifi: UInt8 = 1 << 0
    static let cellular: UInt8 = 1 << 1
    static let wiredEthernet: UInt8 = 1 << 2
    static let loopback: UInt8 = 1 << 3
    static let other: UInt8 = 1 << 4

    let status: Status
    let interfaces: UInt8
    let supportsIPv4: Bool
    let supportsIPv6: Bool
    let supportsDNS: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.status == rhs.status else {
            return false
        }
        guard lhs.status == .satisfied else {
            return true
        }
        return lhs.interfaces == rhs.interfaces
            && lhs.supportsIPv4 == rhs.supportsIPv4
            && lhs.supportsIPv6 == rhs.supportsIPv6
            && lhs.supportsDNS == rhs.supportsDNS
    }

    var description: String {
        let names = [
            (Self.wifi, "wifi"),
            (Self.cellular, "cellular"),
            (Self.wiredEthernet, "ethernet"),
            (Self.loopback, "loopback"),
            (Self.other, "other")
        ].compactMap { interfaces & $0.0 == 0 ? nil : $0.1 }
        let interfaceNames = names.isEmpty ? "none" : names.joined(separator: "+")
        return "status=\(status.rawValue) interfaces=\(interfaceNames) ipv4=\(supportsIPv4) ipv6=\(supportsIPv6) dns=\(supportsDNS)"
    }
}

extension NetworkPathState {
    init(path: NWPath) {
        switch path.status {
        case .satisfied:
            status = .satisfied

        case .unsatisfied:
            status = .unsatisfied

        case .requiresConnection:
            status = .requiresConnection

        @unknown default:
            status = .unknown
        }

        var interfaceMask: UInt8 = 0
        if path.usesInterfaceType(.wifi) {
            interfaceMask |= Self.wifi
        }
        if path.usesInterfaceType(.cellular) {
            interfaceMask |= Self.cellular
        }
        if path.usesInterfaceType(.wiredEthernet) {
            interfaceMask |= Self.wiredEthernet
        }
        if path.usesInterfaceType(.loopback) {
            interfaceMask |= Self.loopback
        }
        if path.usesInterfaceType(.other) {
            interfaceMask |= Self.other
        }
        interfaces = interfaceMask
        supportsIPv4 = path.supportsIPv4
        supportsIPv6 = path.supportsIPv6
        supportsDNS = path.supportsDNS
    }
}

struct NetworkPathChange: Equatable, Sendable {
    let previous: NetworkPathState
    let current: NetworkPathState
}

struct NetworkPathChangeFilter {
    enum Decision: Equatable {
        case ignored
        case schedule
        case cancel
    }

    private var stableState: NetworkPathState?
    private var observedState: NetworkPathState?

    mutating func observe(_ state: NetworkPathState) -> Decision {
        guard let stableState else {
            stableState = state
            observedState = state
            return .ignored
        }
        guard observedState != state else {
            return .ignored
        }
        observedState = state
        return state == stableState ? .cancel : .schedule
    }

    mutating func commit() -> NetworkPathChange? {
        guard let stableState, let observedState, stableState != observedState else {
            return nil
        }
        self.stableState = observedState
        return NetworkPathChange(previous: stableState, current: observedState)
    }
}

final class NetworkChangeMonitor: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "im.narayana.anotherim.network-monitor")
    private let debounceInterval: DispatchTimeInterval
    private let onState: @Sendable (NetworkPathState) -> Void
    private let onChange: @Sendable (NetworkPathChange) -> Void
    private var filter = NetworkPathChangeFilter()
    private var sequence: UInt64 = 0

    init(
        debounceInterval: DispatchTimeInterval = .milliseconds(500),
        onState: @escaping @Sendable (NetworkPathState) -> Void = { _ in },
        onChange: @escaping @Sendable (NetworkPathChange) -> Void
    ) {
        self.debounceInterval = debounceInterval
        self.onState = onState
        self.onChange = onChange
        monitor.pathUpdateHandler = { [weak self] path in
            self?.pathDidChange(path)
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }

    private func pathDidChange(_ path: NWPath) {
        let state = NetworkPathState(path: path)
        onState(state)
        switch filter.observe(state) {
        case .ignored:
            break

        case .schedule:
            scheduleChange()

        case .cancel:
            sequence &+= 1
        }
    }

    private func scheduleChange() {
        sequence &+= 1
        let expectedSequence = sequence
        queue.asyncAfter(deadline: .now() + debounceInterval) { [weak self] in
            guard
                let self,
                self.sequence == expectedSequence,
                let change = self.filter.commit()
            else {
                return
            }
            self.onChange(change)
        }
    }
}
