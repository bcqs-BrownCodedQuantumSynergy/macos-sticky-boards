import Foundation
import Network

@MainActor final class NetworkAvailability {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "work-sticky.network")
    private(set) var isOnline: Bool?
    var onChange: ((Bool) -> Void)?
    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor in
                guard let self, self.isOnline != available else { return }
                self.isOnline = available; self.onChange?(available)
            }
        }
        monitor.start(queue: queue)
    }
    deinit { monitor.cancel() }
}
