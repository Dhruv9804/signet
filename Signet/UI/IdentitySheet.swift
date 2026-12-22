import SwiftUI
import UniformTypeIdentifiers

struct IdentitySheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    private enum Pick { case certificate, profile }
    @State private var pick: Pick?
    @State private var picking = false
    @State private var p12: Data?
    @State private var p12Name: String?
    @State private var profile: Data?
    @State private var profileName: String?
    @State private var password = ""
    @State private var error: String?
    @State private var shake = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Your certificate").font(.system(size: 26, weight: .semibold, design: .rounded))
                Text("Stays in this iPhone's Keychain. It's never uploaded.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            if let identity = model.identity {
                VStack(spacing: 0) {
                    row("Certificate", identity.certificateName)
                    Divider().opacity(0.3)
                    row("Profile", identity.profileName)
                    Divider().opacity(0.3)
                    row("App IDs", identity.appIDPattern)
                    Divider().opacity(0.3)
                    row("Expires", identity.expiry?.formatted(date: .abbreviated, time: .omitted) ?? "–")
                }
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Button("Remove", role: .destructive) { model.removeIdentity() }
                    .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 10) {
                    fileButton("Certificate (.p12)", p12Name, "key.horizontal") { pick = .certificate; picking = true }
                    SecureField("Certificate password", text: $password)
                        .textContentType(.password).padding(16)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    fileButton("Provisioning profile", profileName, "doc.badge.gearshape") { pick = .profile; picking = true }
                }
                .modifier(Shake(travel: CGFloat(shake)))

                if let error {
                    Text(error).font(.footnote).foregroundStyle(.orange).transition(.blurReplace)
                }

                Button(action: save) {
                    Text("Save").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 16)
                        .glassEffect(.regular.tint(Color(red: 0.42, green: 0.52, blue: 1.0).opacity(0.4)).interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .disabled(p12 == nil || profile == nil)
                .opacity(p12 == nil || profile == nil ? 0.4 : 1)
            }
            Spacer(minLength: 0)
        }
        .padding(24).padding(.top, 10)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .animation(.snappy, value: error)
        .animation(.snappy, value: model.identity)
        .onAppear(perform: adoptFilesFromDocuments)
        .fileImporter(isPresented: $picking,
                      allowedContentTypes: pick == .profile ? [.mobileProvision] : [.pkcs12]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return }
            withAnimation(.snappy) {
                if pick == .profile { profile = data; profileName = url.lastPathComponent }
                else { p12 = data; p12Name = url.lastPathComponent }
            }
        }
    }

    /// Picks up a certificate, profile and password file already sitting in Signet's own folder.
    private func adoptFilesFromDocuments() {
        guard model.identity == nil, p12 == nil, profile == nil,
              let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let files = try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil) else { return }
        if let url = files.first(where: { $0.pathExtension.lowercased() == "p12" }), let data = try? Data(contentsOf: url) {
            p12 = data; p12Name = url.lastPathComponent
        }
        if let url = files.first(where: { $0.pathExtension.lowercased() == "mobileprovision" }), let data = try? Data(contentsOf: url) {
            profile = data; profileName = url.lastPathComponent
        }
        if password.isEmpty, let url = files.first(where: { $0.lastPathComponent == "p12-password.txt" }),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            password = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func save() {
        guard let p12, let profile else { return }
        do {
            model.save(try SigningIdentity(raw: .init(p12: p12, password: password, profile: profile)))
            error = nil
            dismiss()
        } catch let failure {
            error = failure.localizedDescription
            withAnimation(.linear(duration: 0.4)) { shake += 1 }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).lineLimit(1).truncationMode(.middle)
        }
        .font(.subheadline).padding(.horizontal, 16).padding(.vertical, 14)
    }

    private func fileButton(_ title: String, _ chosen: String?, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: chosen == nil ? symbol : "checkmark.circle.fill")
                    .foregroundStyle(chosen == nil ? .white.opacity(0.7) : Color(red: 0.45, green: 0.95, blue: 0.75))
                    .contentTransition(.symbolEffect(.replace)).frame(width: 24)
                Text(chosen ?? title).lineLimit(1).truncationMode(.middle)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(16)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Horizontal shake for a rejected entry.
private struct Shake: GeometryEffect {
    var travel: CGFloat
    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 9 * sin(travel * .pi * 4), y: 0))
    }
}
