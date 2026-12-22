import Foundation
import SignetCore

struct DeviceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Turns a library error into a thrown Swift error and frees it.
func check(_ what: String, _ error: UnsafeMutablePointer<IdeviceFfiError>?) throws {
    guard let error else { return }
    let detail = error.pointee.message.map { String(cString: $0) } ?? "code \(error.pointee.code)"
    idevice_error_free(error)
    throw DeviceError(message: "\(what) (\(detail))")
}

/// Runs blocking work off the main thread.
func offMain<T>(_ work: @escaping () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(with: Result { try work() })
        }
    }
}

/// Carries a Swift closure through a C `void *context`.
final class CallbackBox<Value> {
    let call: (Value) -> Void
    init(_ call: @escaping (Value) -> Void) { self.call = call }
    var pointer: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }
    static func from(_ pointer: UnsafeMutableRawPointer?) -> CallbackBox<Value>? {
        pointer.map { Unmanaged<CallbackBox<Value>>.fromOpaque($0).takeUnretainedValue() }
    }
}

/// The record this iPhone issued when it paired with Signet. Kept in the Keychain.
enum PairingStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.signet.pairing",
        kSecAttrAccount as String: "default",
    ]

    static func load() -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func save(_ record: Data) {
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecValueData as String] = record
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func clear() { SecItemDelete(query as CFDictionary) }
}
