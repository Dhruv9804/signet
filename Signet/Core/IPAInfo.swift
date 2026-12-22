import Foundation

/// What we show about an IPA before signing it.
struct IPAInfo: Equatable, Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let appFolder: String
    let iconData: Data?
    let byteCount: Int

    static func == (a: IPAInfo, b: IPAInfo) -> Bool { a.id == b.id }

    enum Failure: LocalizedError {
        case noApp
        var errorDescription: String? { "No app was found inside this IPA." }
    }

    init(url: URL) throws {
        let zip = try ZipReader(url: url)
        guard let plistEntry = zip.entries.first(where: {
            let parts = $0.name.split(separator: "/", omittingEmptySubsequences: false)
            return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
        }) else { throw Failure.noApp }
        let folder = String(plistEntry.name.dropLast("Info.plist".count))
        let plist = try PropertyListSerialization.propertyList(from: zip.read(plistEntry), format: nil) as? [String: Any] ?? [:]

        self.url = url
        appFolder = folder
        name = plist["CFBundleDisplayName"] as? String ?? plist["CFBundleName"] as? String
            ?? String(folder.split(separator: "/").last?.dropLast(4) ?? "App")
        bundleID = plist["CFBundleIdentifier"] as? String ?? "unknown"
        version = plist["CFBundleShortVersionString"] as? String ?? plist["CFBundleVersion"] as? String ?? "–"
        byteCount = zip.data.count

        // Largest top-level PNG whose name matches a declared icon file.
        var iconNames: [String] = []
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            if let icons = plist[key] as? [String: Any], let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
               let files = primary["CFBundleIconFiles"] as? [String] { iconNames += files }
        }
        let candidates = zip.entries.filter { entry in
            guard entry.name.hasPrefix(folder), entry.name.hasSuffix(".png") else { return false }
            let file = entry.name.dropFirst(folder.count)
            return !file.contains("/") && iconNames.contains { file.hasPrefix($0) }
        }
        iconData = candidates.max { $0.size < $1.size }.flatMap { try? zip.read($0) }
    }

    /// Preview-only sample.
    init(sampleNamed name: String, bundleID: String, version: String) {
        url = URL(fileURLWithPath: "/dev/null"); self.name = name; self.bundleID = bundleID
        self.version = version; appFolder = "Payload/\(name).app/"; iconData = nil; byteCount = 48_300_000
    }
}
