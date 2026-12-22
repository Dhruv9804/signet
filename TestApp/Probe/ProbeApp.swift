import ProbeKit
import SwiftUI

@main
struct ProbeApp: App {
    var body: some Scene { WindowGroup { ReportView() } }
}

/// Reads this app's own signing facts so you can see what Signet did to it.
struct Report {
    var rows: [(String, String)] = []

    init() {
        let bundle = Bundle.main
        rows.append(("Bundle ID", bundle.bundleIdentifier ?? "–"))
        if let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"), let data = try? Data(contentsOf: url),
           let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8)),
           let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any] {
            rows.append(("Profile", plist["Name"] as? String ?? "–"))
            rows.append(("Team", (plist["TeamName"] as? String ?? "–") + " · " + ((plist["TeamIdentifier"] as? [String])?.first ?? "–")))
            if let date = plist["ExpirationDate"] as? Date { rows.append(("Runs until", date.formatted(date: .abbreviated, time: .omitted))) }
            let entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
            rows.append(("Debuggable", (entitlements["get-task-allow"] as? Bool ?? false) ? "Yes" : "No"))
        } else {
            rows.append(("Profile", "None embedded"))
        }
        rows.append(("Framework", ProbeKit.greeting()))
        let extensions = (try? FileManager.default.contentsOfDirectory(atPath: bundle.bundlePath + "/PlugIns")) ?? []
        rows.append(("Extension", extensions.isEmpty ? "Removed at signing" : extensions.joined(separator: ", ")))
        rows.append(("Seal", FileManager.default.fileExists(atPath: bundle.bundlePath + "/_CodeSignature/CodeResources") ? "Present" : "Missing"))
    }
}

struct ReportView: View {
    private let report = Report()
    @State private var shown = false

    var body: some View {
        ZStack {
            Color(white: 0.04).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 46)).foregroundStyle(.mint)
                        .symbolEffect(.bounce, value: shown)
                    Text("Signet Probe").font(.system(size: 30, weight: .semibold, design: .rounded))
                    Text("If you can read this, the app was signed and installed.").font(.subheadline).foregroundStyle(.secondary)
                }
                VStack(spacing: 0) {
                    ForEach(Array(report.rows.enumerated()), id: \.offset) { index, row in
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.0).foregroundStyle(.secondary)
                            Spacer(minLength: 16)
                            Text(row.1).multilineTextAlignment(.trailing)
                        }
                        .font(.subheadline).padding(.horizontal, 16).padding(.vertical, 13)
                        .opacity(shown ? 1 : 0).offset(y: shown ? 0 : 10)
                        .animation(.spring(duration: 0.5).delay(Double(index) * 0.06), value: shown)
                        if index < report.rows.count - 1 { Divider().opacity(0.25) }
                    }
                }
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                Spacer()
            }
            .padding(24)
        }
        .preferredColorScheme(.dark)
        .onAppear { shown = true }
    }
}
