import Foundation
import XCTest
@testable import AnotherIM

/// The network monitor's rules: two paths are the same when both are down
/// or both are up the same way; a change is reported once it has held for
/// the debounce, and a path that comes back first is no change at all.
final class NetworkChangeMonitorTests: XCTestCase {
    private func path(
        _ status: NetworkPathState.Status = .satisfied, _ interfaces: UInt8 = NetworkPathState.wifi, ipv6: Bool = true
    ) -> NetworkPathState {
        NetworkPathState(status: status, interfaces: interfaces, supportsIPv4: true, supportsIPv6: ipv6, supportsDNS: true)
    }

    func testTwoPathsDownAreTheSameAndTwoUpAreComparedInFull() {
        XCTAssertEqual(path(.unsatisfied, NetworkPathState.wifi), path(.unsatisfied, NetworkPathState.cellular))
        XCTAssertNotEqual(path(.unsatisfied), path(.requiresConnection))
        XCTAssertNotEqual(path(.satisfied, NetworkPathState.wifi), path(.satisfied, NetworkPathState.cellular))
        XCTAssertNotEqual(path(ipv6: true), path(ipv6: false))
        XCTAssertEqual(path(), path())
    }

    func testAPathIsDescribedByItsInterfaces() {
        let both = path(.satisfied, NetworkPathState.wifi | NetworkPathState.cellular)
        XCTAssertEqual(both.description, "status=satisfied interfaces=wifi+cellular ipv4=true ipv6=true dns=true")
        let all = NetworkPathState.wiredEthernet | NetworkPathState.loopback | NetworkPathState.other
        XCTAssertTrue(path(.satisfied, all).description.contains("interfaces=ethernet+loopback+other"))
        XCTAssertTrue(path(.unknown, 0).description.hasPrefix("status=unknown interfaces=none"))
    }

    func testAChangeIsScheduledCommittedOnceAndCancelledWhenThePathComesBack() {
        var filter = NetworkPathChangeFilter()
        XCTAssertNil(filter.commit(), "nothing seen yet")
        XCTAssertEqual(filter.observe(path()), .ignored, "the first path is where we stand")
        XCTAssertEqual(filter.observe(path()), .ignored)
        XCTAssertEqual(filter.observe(path(.unsatisfied)), .schedule)
        XCTAssertEqual(filter.observe(path(.unsatisfied)), .ignored)
        XCTAssertEqual(filter.observe(path()), .cancel, "back where it was before the debounce")
        XCTAssertNil(filter.commit())

        XCTAssertEqual(filter.observe(path(.satisfied, NetworkPathState.cellular)), .schedule)
        XCTAssertEqual(filter.commit(), NetworkPathChange(previous: path(), current: path(.satisfied, NetworkPathState.cellular)))
        XCTAssertNil(filter.commit(), "reported once")
    }

    func testTheMonitorReportsThePathItStartsOn() async {
        let seen = SeenPaths()
        let monitor = NetworkChangeMonitor(debounceInterval: .milliseconds(1), onState: { seen.add($0) }, onChange: { _ in })
        await waitUntil { !seen.isEmpty }
        withExtendedLifetime(monitor) {}
    }
}

/// The paths a monitor's callback saw, from its queue.
private final class SeenPaths: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [NetworkPathState] = []

    var isEmpty: Bool { lock.withLock { paths.isEmpty } }

    func add(_ path: NetworkPathState) {
        lock.withLock { paths.append(path) }
    }
}
