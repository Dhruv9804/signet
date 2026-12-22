import Foundation
import SignetCore

/// Lets this iPhone pair with Signet as if Signet were a computer on the network.
/// Signet advertises itself, the user picks it in Settings and types the code shown,
/// and the phone hands back a pairing record.
final class Pairer: NSObject, NetServiceDelegate {
    private let lock = NSLock()
    private var cancelled = false
    private var service: NetService?

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    /// Blocking. Returns the pairing record.
    func run(name: String, onCode: @escaping (String) -> Void) throws -> Data {
        var host: OpaquePointer?
        var serviceID: UnsafeMutablePointer<CChar>?
        var txt: UnsafeMutablePointer<UInt8>?
        var txtLength = 0
        var problem: UnsafeMutablePointer<CChar>?
        guard signet_pairing_prepare(name, &host, &serviceID, &txt, &txtLength, &problem) == 0 else { throw Self.failure(problem) }
        defer { signet_pairing_free(host) }
        let id = serviceID.map { String(cString: $0) } ?? name
        signet_string_free(serviceID)
        var records: [String: Data] = [:]
        if let txt {
            let plist = try? PropertyListSerialization.propertyList(from: Data(bytes: txt, count: txtLength), format: nil)
            for (key, value) in plist as? [String: String] ?? [:] { records[key] = Data(value.utf8) }
            signet_data_free(txt, txtLength)
        }

        let (listener, port) = try Self.listen()
        Log.write("pairing: advertising \(id) on port \(port), TXT keys \(records.keys.sorted())")
        defer { close(listener) }
        DispatchQueue.main.sync {
            let service = NetService(domain: "", type: "_remotepairing-pairable-host._tcp.", name: id, port: Int32(port))
            service.setTXTRecord(NetService.data(fromTXTRecord: records))
            service.delegate = self
            service.publish()
            self.service = service
        }
        defer { DispatchQueue.main.async { [service] in service?.stop() } }

        // Wait for the phone to connect, checking for cancel every quarter second.
        var connection: Int32 = -1
        let deadline = Date().addingTimeInterval(180)
        while connection < 0 {
            if isCancelled { throw CancellationError() }
            if Date() > deadline { throw DeviceError(message: "Pairing timed out. Start again when you're ready.") }
            var descriptor = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            if poll(&descriptor, 1, 250) > 0 { connection = accept(listener, nil, nil) }
        }
        defer { close(connection) }
        Log.write("pairing: the phone connected, starting the handshake")

        let box = CallbackBox<String>(onCode)
        var record: UnsafeMutablePointer<UInt8>?
        var length = 0
        guard signet_pairing_accept(host, connection, { code, context in
            if let code { CallbackBox<String>.from(context)?.call(String(cString: code)) }
        }, box.pointer, &record, &length, &problem) == 0, let record else { throw Self.failure(problem) }
        defer { signet_data_free(record, length) }
        return Data(bytes: record, count: length)
    }

    private static func failure(_ message: UnsafeMutablePointer<CChar>?) -> DeviceError {
        let detail = message.map { String(cString: $0) } ?? "unknown"
        signet_string_free(message)
        return DeviceError(message: "Pairing didn't complete (\(detail))")
    }

    func netServiceDidPublish(_ sender: NetService) { Log.write("pairing: Bonjour published \(sender.name)") }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        Log.write("pairing: Bonjour refused to publish: \(errorDict)")
    }

    /// A listening socket on any free port, reachable over IPv4 and IPv6.
    private static func listen() throws -> (Int32, UInt16) {
        let fd = socket(AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else { throw DeviceError(message: "Couldn't open a network socket.") }
        var off: Int32 = 0, on: Int32 = 1
        setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &off, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_addr = in6addr_any
        var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) == 0 && Darwin.listen(fd, 4) == 0 && getsockname(fd, $0, &length) == 0 }
        }
        guard bound else { close(fd); throw DeviceError(message: "Couldn't start listening for the pairing request.") }
        return (fd, UInt16(bigEndian: address.sin6_port))
    }
}
