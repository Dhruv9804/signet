import Foundation
import SignetCore

/// Re-signs an IPA with the developer's identity. Blocking; call off the main thread.
enum Signer {
    static func sign(_ ipa: URL, with identity: SigningIdentity, progress: @escaping (Double) -> Void) throws -> (ipa: URL, note: String?) {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("signing", isDirectory: true)
        let output = files.temporaryDirectory.appendingPathComponent("signed.ipa")
        try? files.removeItem(at: work)
        try? files.removeItem(at: output)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }

        let box = CallbackBox<Double>(progress)
        var message: UnsafeMutablePointer<CChar>?
        let raw = identity.raw
        let code = raw.p12.withUnsafeBytes { p12 in
            raw.profile.withUnsafeBytes { profile in
                signet_sign_ipa(ipa.path, output.path, work.path,
                                p12.bindMemory(to: UInt8.self).baseAddress, p12.count, raw.password,
                                profile.bindMemory(to: UInt8.self).baseAddress, profile.count,
                                { fraction, context in CallbackBox<Double>.from(context)?.call(fraction) },
                                box.pointer, &message)
            }
        }
        let text = message.map { String(cString: $0) }
        signet_string_free(message)
        guard code == 0 else { throw DeviceError(message: text ?? "Signing failed.") }
        return (output, text)
    }
}
