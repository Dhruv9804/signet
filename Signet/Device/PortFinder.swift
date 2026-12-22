import Foundation

/// Finds the port of this iPhone's pairing service by browsing Bonjour.
/// The address is always the loopback peer, so only the port matters.
@MainActor
final class PortFinder: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var pending: [NetService] = []
    private var ports: [Int] = []

    static func find(seconds: Double = 2.5) async -> [Int] {
        let finder = PortFinder()
        finder.browser.delegate = finder
        finder.browser.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
        try? await Task.sleep(for: .seconds(seconds))
        finder.browser.stop()
        finder.pending.forEach { $0.stop() }
        return finder.ports
    }

    nonisolated func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        MainActor.assumeIsolated {
            pending.append(service)
            service.delegate = self
            service.resolve(withTimeout: 2)
        }
    }

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        MainActor.assumeIsolated {
            if sender.port > 0, !ports.contains(sender.port) { ports.append(sender.port) }
        }
    }
}
