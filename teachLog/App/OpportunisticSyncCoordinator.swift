import Foundation
import Network

actor OpportunisticSyncCoordinator {
    typealias Synchronize = @Sendable () async -> Void

    private let synchronize: Synchronize
    private var connectionAvailable: Bool?

    init(synchronize: @escaping Synchronize) {
        self.synchronize = synchronize
    }

    func enteredForeground() async {
        await synchronize()
    }

    func connectionChanged(isAvailable: Bool) async {
        let recovered = connectionAvailable == false && isAvailable
        connectionAvailable = isAvailable
        if recovered { await synchronize() }
    }
}

final class ConnectivityMonitor: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "co.edu.unicauca.teachlog.connectivity")
    private let coordinator: OpportunisticSyncCoordinator

    init(coordinator: OpportunisticSyncCoordinator) {
        self.coordinator = coordinator
    }

    func start() {
        monitor.pathUpdateHandler = { [coordinator] path in
            Task { await coordinator.connectionChanged(isAvailable: path.status == .satisfied) }
        }
        monitor.start(queue: queue)
    }

    func cancel() {
        monitor.cancel()
    }
}
