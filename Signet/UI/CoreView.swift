import SwiftUI

/// The single object on screen. It is an orb when idle, opens into a card for the
/// chosen app, tightens into a progress dial while working and resolves into a check.
struct CoreView: View {
    let phase: Phase
    var onTap: () -> Void

    @State private var spin = false
    @State private var breathe = false

    private var size: CGSize {
        switch phase {
        case .idle: CGSize(width: 208, height: 208)
        case .ready: CGSize(width: 272, height: 328)
        default: CGSize(width: 224, height: 224)
        }
    }

    private var corner: CGFloat { if case .ready = phase { 46 } else { size.width / 2 } }
    private var isIdle: Bool { phase == .idle }
    private var showsDial: Bool { phase.shape == 2 || phase.shape == 3 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            // Idle: a thin arc of light circling the orb.
            Circle()
                .strokeBorder(AngularGradient(colors: [.clear, phase.tint.opacity(0.9), .clear], center: .center), lineWidth: 1.5)
                .frame(width: 246, height: 246)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .opacity(isIdle ? 1 : 0)
                .scaleEffect(isIdle ? 1 : 0.86)

            if phase.shape == 2 { Orbiters(tint: phase.tint).frame(width: 300, height: 300).transition(.opacity) }
            if phase.shape == 3 { Ripples(tint: phase.tint).frame(width: 224, height: 224) }

            ProgressDial(progress: phase.progress, tint: phase.tint)
                .frame(width: 258, height: 258)
                .opacity(showsDial ? 1 : 0)
                .scaleEffect(showsDial ? 1 : 0.9)

            Color.clear
                .frame(width: size.width, height: size.height)
                .glassEffect(.regular, in: shape)
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.03)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .overlay { content.padding(22) }
                .scaleEffect(isIdle && breathe ? 1.035 : 1)
                .shadow(color: phase.tint.opacity(0.22), radius: 40, y: 18)
        }
        .frame(height: 360)
        .contentShape(Rectangle())
        .onTapGesture { if phase.shape <= 1 { onTap() } }
        .onAppear {
            withAnimation(.linear(duration: 7).repeatForever(autoreverses: false)) { spin = true }
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { breathe = true }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(phase.shape <= 1 ? .isButton : [])
        .accessibilityLabel(isIdle ? "Choose an IPA" : "")
    }

    @ViewBuilder private var content: some View {
        ZStack {
            switch phase {
            case .idle:
                Image(systemName: "plus").font(.system(size: 34, weight: .ultraLight))
                    .foregroundStyle(.white.opacity(0.9)).transition(.blurReplace)
            case .ready(let info):
                AppCard(info: info).transition(.blurReplace)
            case .working(_, let stage, _):
                VStack(spacing: 2) {
                    Text("\(Int(phase.progress * 100))")
                        .font(.system(size: 66, weight: .thin, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText(value: phase.progress))
                        .animation(.snappy(duration: 0.25), value: Int(phase.progress * 100))
                    Text(stage.title.uppercased())
                        .font(.caption.weight(.semibold)).tracking(2.2).foregroundStyle(.white.opacity(0.55))
                        .id(stage).transition(.blurReplace)
                }
                .animation(.smooth(duration: 0.35), value: stage)
                .transition(.blurReplace)
            case .done:
                DrawnMark(kind: .check, tint: phase.tint).frame(width: 96, height: 96).transition(.blurReplace)
            case .failed:
                DrawnMark(kind: .cross, tint: phase.tint).frame(width: 84, height: 84).transition(.blurReplace)
            }
        }
    }
}

private struct AppCard: View {
    let info: IPAInfo

    var body: some View {
        VStack(spacing: 14) {
            icon.frame(width: 104, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
            VStack(spacing: 5) {
                Text(info.name).font(.system(size: 24, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                Text(info.bundleID).font(.caption.monospaced()).foregroundStyle(.white.opacity(0.5)).lineLimit(1).minimumScaleFactor(0.6)
            }
            HStack(spacing: 8) {
                tag(info.version)
                tag(ByteCountFormatter.string(fromByteCount: Int64(info.byteCount), countStyle: .file))
            }
        }
    }

    @ViewBuilder private var icon: some View {
        if let data = info.iconData, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
                Text(info.name.prefix(1)).font(.system(size: 46, weight: .medium, design: .rounded))
            }
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.7))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.white.opacity(0.08), in: Capsule())
    }
}

private struct ProgressDial: View {
    let progress: Double
    let tint: Color

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.07), lineWidth: 4)
            Circle().trim(from: 0, to: max(0.001, progress))
                .stroke(AngularGradient(colors: [tint.opacity(progress >= 1 ? 1 : 0.25), tint], center: .center,
                                        startAngle: .zero, endAngle: .degrees(360 * max(0.001, progress))),
                        style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.8), radius: 10)
                .animation(.smooth(duration: 0.3), value: progress)
        }
    }
}

/// Three points of light circling the dial at different speeds.
private struct Orbiters: View {
    let tint: Color

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for i in 0..<3 {
                    let angle = t * (0.7 + 0.35 * Double(i)) + Double(i) * 2.1
                    let radius = size.width / 2 - 6 - CGFloat(i) * 3
                    let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                    let dot = CGFloat(3 - i) + 1.5
                    context.fill(Path(ellipseIn: CGRect(x: point.x - dot / 2, y: point.y - dot / 2, width: dot, height: dot)),
                                 with: .color(tint.opacity(0.85 - 0.2 * Double(i))))
                }
            }
        }
        .blur(radius: 0.6)
        .allowsHitTesting(false)
    }
}

private struct Ripples: View {
    let tint: Color
    @State private var go = false

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle().stroke(tint.opacity(0.55), lineWidth: 1)
                    .scaleEffect(go ? 2.3 : 1).opacity(go ? 0 : 0.8)
                    .animation(.easeOut(duration: 1.5).delay(Double(i) * 0.2), value: go)
            }
        }
        .onAppear { go = true }
        .allowsHitTesting(false)
    }
}

/// A check or cross that draws itself.
private struct DrawnMark: View {
    enum Kind { case check, cross }
    let kind: Kind
    let tint: Color
    @State private var drawn = false

    var body: some View {
        MarkShape(kind: kind).trim(from: 0, to: drawn ? 1 : 0)
            .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            .shadow(color: tint.opacity(0.7), radius: 12)
            .onAppear { withAnimation(.easeOut(duration: 0.55).delay(0.2)) { drawn = true } }
    }

    private struct MarkShape: Shape {
        let kind: Kind
        func path(in r: CGRect) -> Path {
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
            var path = Path()
            switch kind {
            case .check:
                path.move(to: p(0.2, 0.54)); path.addLine(to: p(0.42, 0.74)); path.addLine(to: p(0.8, 0.3))
            case .cross:
                path.move(to: p(0.28, 0.28)); path.addLine(to: p(0.72, 0.72))
                path.move(to: p(0.72, 0.28)); path.addLine(to: p(0.28, 0.72))
            }
            return path
        }
    }
}
