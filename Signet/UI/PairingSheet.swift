import Observation
import SwiftUI
import UserNotifications

@MainActor @Observable
final class PairingModel {
    enum State: Equatable { case idle, waiting, code(String), paired, failed(String) }
    var state: State = .idle
    private var pairer: Pairer?
    private var background: UIBackgroundTaskIdentifier = .invalid

    func start() {
        let pairer = Pairer()
        self.pairer = pairer
        withAnimation(.snappy) { state = .waiting }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        // Pairing is confirmed in Settings, so keep running while Signet is in the background.
        background = UIApplication.shared.beginBackgroundTask(withName: "Pairing") { [weak self] in
            Task { @MainActor in
                Log.write("pairing: iOS ended our background time")
                self?.cancel()
            }
        }
        Task {
            do {
                let record = try await offMain {
                    try pairer.run(name: "Signet") { code in Task { @MainActor in self.show(code) } }
                }
                PairingStore.save(record)
                Log.write("pairing: complete, record \(record.count) bytes saved")
                withAnimation(.snappy) { state = .paired }
                notify("Paired", "Return to Signet to finish installing.")
            } catch is CancellationError {
                Log.write("pairing: cancelled")
                withAnimation(.snappy) { state = .idle }
            } catch {
                Log.write("pairing: FAILED \(error.localizedDescription)")
                withAnimation(.snappy) { state = .failed(error.localizedDescription) }
            }
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
    }

    func cancel() { pairer?.cancel() }

    private func show(_ code: String) {
        Log.write("pairing: code issued and shown")
        withAnimation(.snappy) { state = .code(code) }
        notify("Pairing code \(code)", "Type this code in Settings to pair with Signet.")
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "pairing", content: content, trigger: nil))
    }
}

struct PairingSheet: View {
    let model: AppModel
    @State private var pairing = PairingModel()
    @Environment(\.dismiss) private var dismiss
    private let tint = Color(red: 0.42, green: 0.52, blue: 1.0)

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Pair this iPhone").font(.system(size: 26, weight: .semibold, design: .rounded))
                Text(model.pairingNote ?? "A one-time step so Signet can install apps here.").font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Group {
                switch pairing.state {
                case .code(let code):
                    VStack(spacing: 8) {
                        Text(code).font(.system(size: 46, weight: .light, design: .monospaced)).tracking(8)
                            .contentTransition(.numericText())
                        Text("Type this code in Settings").font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 26)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                case .paired:
                    Label("Paired", systemImage: "checkmark.circle.fill")
                        .font(.title3.weight(.medium)).foregroundStyle(Color(red: 0.45, green: 0.95, blue: 0.75))
                        .frame(maxWidth: .infinity).padding(.vertical, 30)
                default:
                    VStack(alignment: .leading, spacing: 14) {
                        step(1, "Tap Start, then open Settings.")
                        step(2, "In Privacy & Security, open Developer Mode and choose Signet.")
                        step(3, "Type the code Signet sends you as a notification.")
                    }
                }
            }
            .transition(.blurReplace)

            if case .failed(let message) = pairing.state {
                Text(message).font(.footnote).foregroundStyle(.orange)
            }

            Button {
                switch pairing.state {
                case .idle, .failed: pairing.start()
                case .waiting, .code: pairing.cancel()
                case .paired: dismiss()
                }
            } label: {
                HStack(spacing: 10) {
                    if pairing.state == .waiting { ProgressView().controlSize(.small) }
                    Text(buttonTitle).font(.headline)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 16)
                .glassEffect(.regular.tint(tint.opacity(isBusy ? 0 : 0.4)).interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
        .padding(24).padding(.top, 10)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .sensoryFeedback(.success, trigger: pairing.state == .paired)
        .onChange(of: pairing.state) { _, state in
            guard state == .paired else { return }
            Task {
                try? await Task.sleep(for: .seconds(1))
                dismiss()
                model.install()
            }
        }
        .onDisappear { pairing.cancel() }
    }

    private var isBusy: Bool {
        switch pairing.state {
        case .waiting, .code: true
        default: false
        }
    }

    private var buttonTitle: String {
        switch pairing.state {
        case .idle: "Start"
        case .waiting: "Waiting for Settings…"
        case .code: "Cancel"
        case .paired: "Continue"
        case .failed: "Try Again"
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(number)").font(.footnote.weight(.semibold).monospacedDigit())
                .frame(width: 26, height: 26).background(.white.opacity(0.1), in: Circle())
            Text(text).font(.body).fixedSize(horizontal: false, vertical: true)
        }
    }
}
