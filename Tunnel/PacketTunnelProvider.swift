import NetworkExtension

/// Reflects IPv4 packets addressed to the loopback peer back into the tunnel
/// with source and destination swapped. Nothing leaves the device.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    override func startTunnel(options: [String: NSObject]?) async throws {
        let ipv4 = NEIPv4Settings(addresses: [Loopback.interfaceAddress], subnetMasks: [Loopback.mask])
        ipv4.includedRoutes = [NEIPv4Route(destinationAddress: Loopback.peerAddress, subnetMask: Loopback.mask)]
        ipv4.excludedRoutes = [.default()]
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: Loopback.peerAddress)
        settings.ipv4Settings = ipv4
        settings.mtu = 1500
        try await setTunnelNetworkSettings(settings)
        reflect()
    }

    override func stopTunnel(with reason: NEProviderStopReason) async {}

    private func reflect() {
        packetFlow.readPackets { [weak self] packets, protocols in
            guard let self else { return }
            var out = packets
            for i in out.indices where protocols[i].int32Value == AF_INET && out[i].count >= 20 {
                out[i].withUnsafeMutableBytes { raw in
                    let b = raw.bindMemory(to: UInt8.self)
                    for o in 0..<4 { b.swapAt(12 + o, 16 + o) }
                }
            }
            self.packetFlow.writePackets(out, withProtocols: protocols)
            self.reflect()
        }
    }
}
