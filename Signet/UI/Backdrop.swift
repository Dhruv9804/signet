import SwiftUI

/// Near-black canvas with two slow, blurred light sources that take on the current tint.
struct Backdrop: View {
    let tint: Color
    @State private var drift = false

    var body: some View {
        ZStack {
            Color(white: 0.035)
            Circle().fill(tint).frame(width: 420, height: 420).blur(radius: 130).opacity(0.34)
                .offset(x: drift ? 70 : -80, y: drift ? -210 : -150)
            Circle().fill(tint).frame(width: 320, height: 320).blur(radius: 140).opacity(0.16)
                .offset(x: drift ? -110 : 90, y: drift ? 330 : 270)
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}
