import Foundation
import Network
import Combine

/// Observes the system path so the UI can show an honest offline banner and
/// re-enable sends as soon as Wi-Fi/4G comes back. NWPathMonitor also covers
/// Wi-Fi↔cellular handover and VPN tunnels; it never fabricates connectivity.
@MainActor
final class ConnectivityMonitor: ObservableObject {
    @Published private(set) var isOnline = true
    @Published private(set) var isExpensive = false
    @Published private(set) var interface: String = ""

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.astrix.agentdeck.connectivity", qos: .utility)
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let expensive = path.isExpensive
            let name: String
            if path.usesInterfaceType(.wifi) {
                name = "Wi-Fi"
            } else if path.usesInterfaceType(.cellular) {
                name = "4G/5G"
            } else if path.usesInterfaceType(.wiredEthernet) {
                name = "Ethernet"
            } else if path.usesInterfaceType(.other) {
                name = "VPN/khác"
            } else {
                name = ""
            }
            Task { @MainActor in
                guard let self else { return }
                self.isOnline = online
                self.isExpensive = expensive
                self.interface = name
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
