import Observation
import SwiftUI

enum Phase: Equatable {
    case idle
    case ready(IPAInfo)
    case working(IPAInfo, Stage, Double)
    case done(IPAInfo)
    case failed(IPAInfo?, String)

    /// Changes only when the screen's overall shape changes.
    var shape: Int {
        switch self {
        case .idle: 0
        case .ready: 1
        case .working: 2
        case .done: 3
        case .failed: 4
        }
    }

    var tint: Color {
        switch self {
        case .idle, .ready: Color(red: 0.42, green: 0.52, blue: 1.0)
        case .working: Color(red: 0.66, green: 0.50, blue: 1.0)
        case .done: Color(red: 0.45, green: 0.95, blue: 0.75)
        case .failed: Color(red: 1.0, green: 0.45, blue: 0.40)
        }
    }

    var info: IPAInfo? {
        switch self {
        case .idle: nil
        case .ready(let i), .working(let i, _, _), .done(let i): i
        case .failed(let i, _): i
        }
    }

    /// 0...1 across all stages.
    var progress: Double {
        switch self {
        case .working(_, let stage, let p): (Double(stage.rawValue) + p) / Double(Stage.allCases.count)
        case .done: 1
        default: 0
        }
    }
}

@MainActor @Observable
final class AppModel {
    var phase: Phase = .idle
    var identity: SigningIdentity? = IdentityStore.load()
    var showIdentity = false
    var showPairing = false
    /// Why pairing is being asked for again, when it is.
    var pairingNote: String?
    /// Something worth telling the user after a successful install.
    var note: String?
    #if targetEnvironment(simulator)
    let engine: InstallEngine = PreviewEngine()
    #else
    let engine: InstallEngine = DeviceEngine()
    #endif
    private var task: Task<Void, Never>?

    init() {
        Log.start()
        Log.write("certificate: \(identity.map { "\($0.certificateName), profile \($0.profileName) [\($0.appIDPattern)], \($0.daysLeft ?? -1) days left" } ?? "none"), paired: \(PairingStore.load() != nil)")
        #if DEBUG
        applyLaunchArguments()
        #endif
        // `-autoInstall <file in Documents>` runs the whole pipeline without taps, for testing from a Mac.
        let arguments = ProcessInfo.processInfo.arguments
        if let i = arguments.firstIndex(of: "-autoInstall"), i + 1 < arguments.count,
           let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let file = docs.appendingPathComponent(arguments[i + 1])
            Task {
                try? await Task.sleep(for: .seconds(1))
                Log.write("autoInstall: \(file.lastPathComponent)")
                open(ipa: file)
                install()
            }
        }
    }

    func open(ipa picked: URL) {
        do {
            // Copy in so the file stays readable after the picker's access ends.
            let scoped = picked.startAccessingSecurityScopedResource()
            defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
            let local = FileManager.default.temporaryDirectory.appendingPathComponent("current.ipa")
            try? FileManager.default.removeItem(at: local)
            try FileManager.default.copyItem(at: picked, to: local)
            let info = try IPAInfo(url: local)
            set(.ready(info))
        } catch {
            set(.failed(nil, error.localizedDescription))
        }
    }

    func install() {
        guard case .ready(let info) = phase else { return }
        guard let identity else { showIdentity = true; return }
        if identity.isExpired {
            return set(.failed(info, "Your certificate or profile has expired."))
        }
        if !identity.covers(bundleID: info.bundleID) {
            return set(.failed(info, "Your profile covers \(identity.appIDPattern), not \(info.bundleID)."))
        }
        if !engine.isPreview && PairingStore.load() == nil {
            Log.write("install: not paired yet, opening pairing")
            pairingNote = nil
            showPairing = true
            return
        }
        note = nil
        set(.working(info, .verify, 0))
        task = Task {
            do {
                note = try await engine.run(ipa: info, identity: identity) { [weak self] stage, value in
                    guard let self, case .working = self.phase else { return }
                    self.phase = .working(info, stage, value)
                }
                set(.done(info))
            } catch is CancellationError {
                set(.ready(info))
            } catch EngineError.needsPairing {
                set(.ready(info))
                pairingNote = "This iPhone didn't accept the saved pairing. Pair once more."
                showPairing = true
            } catch {
                set(.failed(info, error.localizedDescription))
            }
        }
    }

    func cancel() { task?.cancel() }

    func reset() {
        task?.cancel()
        set(.idle)
    }

    func retry() {
        if let info = phase.info { set(.ready(info)) } else { set(.idle) }
    }

    func save(_ identity: SigningIdentity) {
        IdentityStore.save(identity)
        Log.write("certificate saved: \(identity.certificateName), profile \(identity.profileName) [\(identity.appIDPattern)]")
        withAnimation(.snappy) { self.identity = identity }
    }

    func removeIdentity() {
        IdentityStore.clear()
        withAnimation(.snappy) { identity = nil }
    }

    private func set(_ next: Phase) {
        switch next {
        case .idle: Log.write("state: idle")
        case .ready(let info): Log.write("state: ready \(info.name) \(info.bundleID) \(info.version) \(info.byteCount) bytes")
        case .working: Log.write("state: working")
        case .done(let info): Log.write("state: DONE \(info.bundleID) note=\(note ?? "none")")
        case .failed(_, let message): Log.write("state: FAILED \(message)")
        }
        withAnimation(.spring(duration: 0.7, bounce: 0.26)) { phase = next }
    }

    #if DEBUG
    /// `-demo ready|working|done|failed|pairing|run` and `-demoIdentity` (reads Documents/demo.p12 + demo.mobileprovision).
    private func applyLaunchArguments() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-demoIdentity"),
           let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let p12 = try? Data(contentsOf: docs.appendingPathComponent("demo.p12")),
           let profile = try? Data(contentsOf: docs.appendingPathComponent("demo.mobileprovision")) {
            do { identity = try SigningIdentity(raw: .init(p12: p12, password: "demo", profile: profile)) }
            catch { print("demo identity failed: \(error.localizedDescription)") }
        }
        // `-selfTestSign`: sign Documents/test.ipa with the demo identity and write the outcome next to it.
        if args.contains("-selfTestSign"), let identity,
           let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            Task {
                var lines: [String] = []
                do {
                    let result = try await offMain {
                        try Signer.sign(docs.appendingPathComponent("test.ipa"), with: identity) { _ in }
                    }
                    let out = docs.appendingPathComponent("signed.ipa")
                    try? FileManager.default.removeItem(at: out)
                    try FileManager.default.moveItem(at: result.ipa, to: out)
                    lines.append("OK note=\(result.note ?? "none")")
                } catch { lines.append("ERR \(error.localizedDescription)") }
                try? lines.joined(separator: "\n").write(to: docs.appendingPathComponent("selftest.txt"), atomically: true, encoding: .utf8)
            }
        }
        guard let i = args.firstIndex(of: "-demo"), i + 1 < args.count else { return }
        let sample = IPAInfo(sampleNamed: "Lumen", bundleID: "com.example.lumen", version: "2.4.1")
        switch args[i + 1] {
        case "ready": phase = .ready(sample)
        case "working": phase = .working(sample, .sign, 0.4)
        case "done": phase = .done(sample)
        case "failed": phase = .failed(sample, "Your profile covers com.example.*, not com.other.app.")
        case "pairing": phase = .ready(sample); showPairing = true
        case "run": phase = .ready(sample); Task { try? await Task.sleep(for: .seconds(1)); install() }
        default: break
        }
    }
    #endif
}
