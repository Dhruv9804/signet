import Foundation
import Security

/// A developer's own signing certificate plus the provisioning profile that goes with it.
struct SigningIdentity: Equatable {
    struct Raw: Codable, Equatable {
        var p12: Data
        var password: String
        var profile: Data
    }

    let raw: Raw
    let certificateName: String
    let certificateExpiry: Date?
    let profileName: String
    let profileExpiry: Date?
    let teamID: String
    let appIDPattern: String
    let deviceCount: Int?

    enum Failure: LocalizedError {
        case wrongPassword, badCertificate, badProfile, certificateNotInProfile
        var errorDescription: String? {
            switch self {
            case .wrongPassword: "That password doesn't unlock the certificate."
            case .badCertificate: "This .p12 doesn't contain a signing certificate with its private key."
            case .badProfile: "This provisioning profile couldn't be read."
            case .certificateNotInProfile: "This profile doesn't include that certificate. Pick the profile created for it."
            }
        }
    }

    init(raw: Raw) throws {
        var items: CFArray?
        let status = SecPKCS12Import(raw.p12 as CFData, [kSecImportExportPassphrase as String: raw.password] as CFDictionary, &items)
        if status == errSecAuthFailed { throw Failure.wrongPassword }
        guard status == errSecSuccess, let first = (items as? [[String: Any]])?.first,
              let identityRef = first[kSecImportItemIdentity as String] else { throw Failure.badCertificate }
        var cert: SecCertificate?
        SecIdentityCopyCertificate(identityRef as! SecIdentity, &cert)
        guard let cert else { throw Failure.badCertificate }

        let profile = try ProvisioningProfile(data: raw.profile)
        let der = SecCertificateCopyData(cert) as Data
        guard profile.certificates.contains(der) else { throw Failure.certificateNotInProfile }

        self.raw = raw
        certificateName = SecCertificateCopySubjectSummary(cert) as String? ?? "Certificate"
        certificateExpiry = SecCertificateCopyNotValidAfterDate(cert) as Date?
        profileName = profile.name
        profileExpiry = profile.expiry
        teamID = profile.teamID
        appIDPattern = profile.appIDPattern
        deviceCount = profile.deviceCount
    }

    /// The earlier of the two expiry dates: when installs made with this identity stop launching.
    var expiry: Date? { [certificateExpiry, profileExpiry].compactMap { $0 }.min() }
    var daysLeft: Int? { expiry.map { Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0 } }
    var isExpired: Bool { (daysLeft ?? 1) < 0 }

    /// Whether the profile can sign this bundle identifier as-is.
    func covers(bundleID: String) -> Bool {
        let pattern = appIDPattern
        if pattern == "*" { return true }
        if pattern.hasSuffix(".*") { return bundleID.hasPrefix(pattern.dropLast(1)) }
        return pattern == bundleID
    }
}

struct ProvisioningProfile {
    let name: String
    let teamID: String
    let expiry: Date?
    let appIDPattern: String
    let deviceCount: Int?
    let certificates: [Data]

    init(data: Data) throws {
        // A .mobileprovision is a signed envelope around an XML plist; read the plist out of it.
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any]
        else { throw SigningIdentity.Failure.badProfile }
        name = plist["Name"] as? String ?? "Profile"
        teamID = (plist["TeamIdentifier"] as? [String])?.first ?? ""
        expiry = plist["ExpirationDate"] as? Date
        certificates = plist["DeveloperCertificates"] as? [Data] ?? []
        deviceCount = (plist["ProvisionedDevices"] as? [String])?.count
        let entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
        let appID = entitlements["application-identifier"] as? String ?? "*"
        // Drop the "TEAMID." prefix.
        appIDPattern = appID.split(separator: ".", maxSplits: 1).count == 2 ? String(appID.split(separator: ".", maxSplits: 1)[1]) : appID
    }
}

/// Keeps the identity in the Keychain, on this device only.
enum IdentityStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.signet.identity",
        kSecAttrAccount as String: "default",
    ]

    static func load() -> SigningIdentity? {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let raw = try? PropertyListDecoder().decode(SigningIdentity.Raw.self, from: data) else { return nil }
        return try? SigningIdentity(raw: raw)
    }

    static func save(_ identity: SigningIdentity) {
        guard let data = try? PropertyListEncoder().encode(identity.raw) else { return }
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func clear() { SecItemDelete(query as CFDictionary) }
}
