import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let ipa = UTType(filenameExtension: "ipa") ?? .data
    static let mobileProvision = UTType(filenameExtension: "mobileprovision") ?? .data
}

struct RootView: View {
    @State private var model = AppModel()
    @State private var pickingIPA = false

    var body: some View {
        @Bindable var model = model
        ZStack {
            Backdrop(tint: model.phase.tint)
            VStack(spacing: 0) {
                header
                Spacer(minLength: 12)
                CoreView(phase: model.phase) { pickingIPA = true }
                caption.frame(height: 76, alignment: .top).padding(.top, 6)
                Spacer(minLength: 12)
                StageRail(phase: model.phase).padding(.bottom, 22)
                action
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .preferredColorScheme(.dark)
        .fileImporter(isPresented: $pickingIPA, allowedContentTypes: [.ipa]) { result in
            if case .success(let url) = result { model.open(ipa: url) }
        }
        .sheet(isPresented: $model.showIdentity) { IdentitySheet(model: model) }
        .sheet(isPresented: $model.showPairing) { PairingSheet(model: model) }
        .sensoryFeedback(trigger: model.phase.shape) { _, new in
            switch new {
            case 1: .selection
            case 2: .impact(weight: .medium)
            case 3: .success
            case 4: .error
            default: nil
            }
        }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: stage)
    }

    private var stage: Stage? { if case .working(_, let s, _) = model.phase { s } else { nil } }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Signet").font(.system(size: 21, weight: .semibold, design: .rounded))
            if model.engine.isPreview {
                Text("PREVIEW").font(.system(size: 9, weight: .bold)).tracking(1.2)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.white.opacity(0.1), in: Capsule()).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Button { model.showIdentity = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.identity == nil ? "plus.circle" : "checkmark.seal.fill")
                        .foregroundStyle(model.identity == nil ? .white : model.phase.tint)
                        .contentTransition(.symbolEffect(.replace))
                    Text(model.identity?.teamID.isEmpty == false ? model.identity!.teamID : (model.identity == nil ? "Add certificate" : "Certificate"))
                    if let days = model.identity?.daysLeft {
                        Text(days < 0 ? "expired" : "\(days)d").foregroundStyle(days < 14 ? Color.orange : .white.opacity(0.5))
                    }
                }
                .font(.footnote.weight(.medium)).padding(.horizontal, 13).padding(.vertical, 9)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var caption: some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 22, weight: .semibold, design: .rounded))
            Text(subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .id(model.phase.shape).transition(.blurReplace)
    }

    private var title: String {
        switch model.phase {
        case .idle: "Choose an IPA"
        case .ready: "Ready to sign"
        case .working: "Working"
        case .done(let info): "\(info.name) is installed"
        case .failed: "Couldn't finish"
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .idle: "Signed with your certificate. Installed on this iPhone."
        case .ready(let info):
            if let identity = model.identity {
                identity.covers(bundleID: info.bundleID) ? "Using \(identity.profileName)" : "Your profile covers \(identity.appIDPattern) only."
            } else { "Add your certificate to continue." }
        case .working: "Keep Signet open."
        case .done: model.engine.isPreview ? "Preview run. Nothing was installed." : (model.note ?? "It's on your Home Screen.")
        case .failed(_, let message): message
        }
    }

    private var action: some View {
        Button {
            switch model.phase {
            case .idle: pickingIPA = true
            case .ready: model.install()
            case .working: model.cancel()
            case .done: model.reset()
            case .failed: model.retry()
            }
        } label: {
            Text(actionTitle).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 17)
                .contentTransition(.interpolate)
                .glassEffect(.regular.tint(model.phase.tint.opacity(model.phase.shape == 2 ? 0 : 0.38)).interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
    }

    private var actionTitle: String {
        switch model.phase {
        case .idle: "Browse"
        case .ready: model.identity == nil ? "Add Certificate" : "Sign & Install"
        case .working: "Cancel"
        case .done: "Done"
        case .failed: "Try Again"
        }
    }
}

/// Five hairlines, one per stage, that fill as the work moves along.
private struct StageRail: View {
    let phase: Phase

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Stage.allCases, id: \.self) { stage in
                Capsule().fill(.white.opacity(0.1))
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in
                            Capsule().fill(phase.tint).frame(width: geo.size.width * fill(stage))
                        }
                    }
                    .frame(height: 3)
            }
        }
        .frame(width: 200)
        .opacity(phase.shape == 2 ? 1 : 0)
        .animation(.smooth(duration: 0.3), value: phase.progress)
    }

    private func fill(_ stage: Stage) -> Double {
        min(1, max(0, phase.progress * Double(Stage.allCases.count) - Double(stage.rawValue)))
    }
}
