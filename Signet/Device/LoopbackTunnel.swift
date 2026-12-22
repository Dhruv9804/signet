import Foundation
import NetworkExtension

/// Starts the on-device loopback so the app can reach this iPhone's developer services.
enum LoopbackTunnel {
    static func ensureRunning() async throws {
        let bundleID = (Bundle.main.bundleIdentifier ?? "com.example.signet") + ".tunnel"
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        let manager = managers.first {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == bundleID
        } ?? NETunnelProviderManager()

        let configuration = NETunnelProviderProtocol()
        configuration.providerBundleIdentifier = bundleID
        configuration.serverAddress = "This iPhone"
        manager.protocolConfiguration = configuration
        manager.localizedDescription = "Signet Loopback"
        manager.isEnabled = true
        do {
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
        } catch {
            Log.write("loopback: saving the VPN configuration failed: \(error.localizedDescription)")
            throw DeviceError(message: "Signet needs permission to add its loopback connection. Tap Allow when asked.")
        }

        if manager.connection.status != .connected {
            try manager.connection.startVPNTunnel()
        }
        for _ in 0..<50 {
            if manager.connection.status == .connected { Log.write("loopback: connected"); return }
            try await Task.sleep(for: .milliseconds(200))
        }
        Log.write("loopback: gave up, status=\(manager.connection.status.rawValue)")
        throw DeviceError(message: "The loopback connection didn't start. Turn off other VPNs and try again.")
    }
}
