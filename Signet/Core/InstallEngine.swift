import Foundation

enum Stage: Int, CaseIterable, Equatable {
    case verify, sign, connect, upload, install

    var title: String {
        switch self {
        case .verify: "Checking"
        case .sign: "Signing"
        case .connect: "Connecting"
        case .upload: "Transferring"
        case .install: "Installing"
        }
    }
}

/// Signs an IPA with the developer's identity and installs it on this device.
protocol InstallEngine {
    /// True when this engine only simulates the pipeline.
    /// `run` returns an optional note for the user, such as extensions that were left out.
    var isPreview: Bool { get }
    func run(ipa: IPAInfo, identity: SigningIdentity,
             progress: @escaping @MainActor (Stage, Double) -> Void) async throws -> String?
}

/// Stands in until the signing and device layers are linked. Installs nothing.
struct PreviewEngine: InstallEngine {
    let isPreview = true
    func run(ipa: IPAInfo, identity: SigningIdentity,
             progress: @escaping @MainActor (Stage, Double) -> Void) async throws -> String? {
        for stage in Stage.allCases {
            for step in 0...24 {
                try await Task.sleep(for: .milliseconds(stage == .sign || stage == .install ? 45 : 22))
                await progress(stage, Double(step) / 24)
            }
        }
        return nil
    }
}
