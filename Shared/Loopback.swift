import Foundation

/// Addresses for the on-device loopback. Traffic sent to `peer` is reflected
/// back to this iPhone, so the app can reach the phone's own developer services.
enum Loopback {
    static let interfaceAddress = "10.7.1.1"
    static let peerAddress = "10.7.0.1"
    static let mask = "255.255.255.255"
}
