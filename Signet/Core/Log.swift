import Foundation
#if !targetEnvironment(simulator)
import SignetCore
#endif

/// A plain-text trace in Signet's own folder (Documents/signet.log), so a failed run can be
/// read back from the phone. Never write passwords, pairing codes or key material here.
enum Log {
    private static let queue = DispatchQueue(label: "signet.log")
    private static let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private static let url = folder.appendingPathComponent("signet.log")
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static func start() {
        queue.sync {
            // Keep the previous run for comparison, start this one clean.
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("signet.previous.log"))
            try? FileManager.default.moveItem(at: url, to: folder.appendingPathComponent("signet.previous.log"))
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let info = Bundle.main.infoDictionary
        write("Signet \(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?")) on iOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        #if !targetEnvironment(simulator)
        let path = folder.appendingPathComponent("device-library.log").path
        try? FileManager.default.removeItem(atPath: path)
        let result = path.withCString { idevice_init_logger(Disabled, Debug, UnsafeMutablePointer(mutating: $0)) }
        write("device library log: \(result == Success ? "on" : "not started (\(result.rawValue))")")
        #endif
    }

    static func write(_ message: String) {
        let line = "\(stamp.string(from: Date())) \(message)\n"
        queue.async {
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }
}
