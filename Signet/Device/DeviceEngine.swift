import Foundation
import SignetCore

enum EngineError: Error {
    /// No pairing yet, or the phone no longer accepts the saved one.
    case needsPairing
}

/// An open connection to this iPhone's developer services through the loopback.
/// All methods block; use them off the main thread.
final class DeviceSession {
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?

    init(record: Data, ports: [Int]) throws {
        idevice_set_global_timeout(20)
        var pairing: OpaquePointer?
        try record.withUnsafeBytes {
            try check("The saved pairing is unreadable", rp_pairing_file_from_bytes($0.bindMemory(to: UInt8.self).baseAddress, UInt($0.count), &pairing))
        }
        defer { rp_pairing_file_free(pairing) }

        var failure: Error = DeviceError(message: "Couldn't find this iPhone's pairing service. Check that Wi-Fi is on.")
        for port in ports {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = UInt16(port).bigEndian
            inet_pton(AF_INET, Loopback.peerAddress, &address.sin_addr)
            do {
                try withUnsafePointer(to: &address) {
                    try $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        try check("Couldn't connect to this iPhone", tunnel_create_rppairing($0, socklen_t(MemoryLayout<sockaddr_in>.size), "Signet", pairing, nil, nil, &adapter, &handshake))
                    }
                }
                return
            } catch {
                Log.write("connect: port \(port) failed: \(error.localizedDescription)")
                failure = error
            }
        }
        throw failure
    }

    deinit {
        rsd_handshake_free(handshake)
        adapter_free(adapter)
    }

    /// Copies a file into the phone's staging area and returns its path there.
    func upload(_ file: URL, progress: (Double) -> Void) throws -> String {
        var afc: OpaquePointer?
        try check("Couldn't open file transfer", afc_client_connect_rsd(adapter, handshake, &afc))
        defer { afc_client_free(afc) }
        if let error = afc_make_directory(afc, "/PublicStaging") { idevice_error_free(error) }

        let path = "/PublicStaging/signet.ipa"
        var remote: OpaquePointer?
        try check("Couldn't start the transfer", afc_file_open(afc, path, AfcWrOnly, &remote))
        let local = try FileHandle(forReadingFrom: file)
        defer { try? local.close() }
        let total = max(1, (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 1)
        var sent = 0
        do {
            while let chunk = try local.read(upToCount: 1 << 20), !chunk.isEmpty {
                try Task.checkCancellation()
                try chunk.withUnsafeBytes {
                    try check("The transfer was interrupted", afc_file_write(remote, $0.bindMemory(to: UInt8.self).baseAddress, chunk.count))
                }
                sent += chunk.count
                progress(Double(sent) / Double(total))
            }
        } catch {
            if let e = afc_file_close(remote) { idevice_error_free(e) }
            throw error
        }
        try check("Couldn't finish the transfer", afc_file_close(remote))
        return path
    }

    func install(_ path: String, progress: @escaping (Double) -> Void) throws {
        var proxy: OpaquePointer?
        try check("Couldn't reach the installer", installation_proxy_connect_rsd(adapter, handshake, &proxy))
        defer { installation_proxy_client_free(proxy) }
        let box = CallbackBox<Double>(progress)
        try check("iOS refused the app", installation_proxy_install_with_callback(proxy, path, nil, { percent, context in
            CallbackBox<Double>.from(context)?.call(min(1, Double(percent) / 100))
        }, box.pointer))
    }

    func remove(_ path: String) {
        var afc: OpaquePointer?
        if let error = afc_client_connect_rsd(adapter, handshake, &afc) { idevice_error_free(error); return }
        if let error = afc_remove_path(afc, path) { idevice_error_free(error) }
        afc_client_free(afc)
    }
}

/// Signs with the developer's certificate, then installs through this iPhone's own services.
struct DeviceEngine: InstallEngine {
    let isPreview = false

    func run(ipa: IPAInfo, identity: SigningIdentity,
             progress: @escaping @MainActor (Stage, Double) -> Void) async throws -> String? {
        guard let record = PairingStore.load() else { throw EngineError.needsPairing }
        let report: (Stage) -> (Double) -> Void = { stage in { value in Task { @MainActor in progress(stage, value) } } }
        await progress(.verify, 1)

        Log.write("sign: start")
        let signed = try await offMain { try Signer.sign(ipa.url, with: identity, progress: report(.sign)) }
        defer { try? FileManager.default.removeItem(at: signed.ipa) }
        let size = (try? signed.ipa.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        Log.write("sign: ok, \(size) bytes, note=\(signed.note ?? "none")")
        try Task.checkCancellation()

        await progress(.connect, 0.1)
        Log.write("connect: starting loopback")
        try await LoopbackTunnel.ensureRunning()
        await progress(.connect, 0.4)
        let ports = await PortFinder.find()
        Log.write("connect: pairing service ports found: \(ports)")
        await progress(.connect, 0.7)
        let session: DeviceSession
        do {
            session = try await offMain { try DeviceSession(record: record, ports: ports) }
        } catch {
            // The phone answers a pairing it doesn't recognise by dropping the connection.
            let text = error.localizedDescription
            if !ports.isEmpty, text.contains("ConnectionReset") || text.contains("PairVerify") {
                Log.write("connect: the phone rejected the saved pairing; clearing it")
                PairingStore.clear()
                throw EngineError.needsPairing
            }
            throw error
        }
        Log.write("connect: tunnel open")
        try Task.checkCancellation()

        let staged = try await offMain { try session.upload(signed.ipa, progress: report(.upload)) }
        Log.write("upload: done -> \(staged)")
        try Task.checkCancellation()
        do {
            try await offMain { try session.install(staged, progress: report(.install)) }
            Log.write("install: accepted by iOS")
        } catch {
            Log.write("install: error \(error.localizedDescription)")
            await offMainQuietly { session.remove(staged) }
            throw error
        }
        await offMainQuietly { session.remove(staged) }
        return signed.note
    }

    private func offMainQuietly(_ work: @escaping () -> Void) async {
        _ = try? await offMain(work)
    }
}
