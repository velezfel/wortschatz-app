import SwiftUI

/// Full-screen celebration shown once a day, when the Tagestraining is completed:
/// a golden star drops in with a bounce over slowly turning rays, confetti in the
/// genus colours (der blue, die red, das green) falls, and a short summary follows.
/// With "Bewegung reduzieren" on, it simply fades in without confetti or rotation.
struct DailyCelebrationView: View {
    let wordCount: Int
    let minutesToday: Int
    let sessionRight: Int
    /// Closes the overlay and keeps studying.
    let onContinue: () -> Void
    /// Closes the overlay and leaves the study screen.
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var starShown = false
    @State private var textShown = false
    @State private var raysTurning = false
    @State private var starBounce = 0

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            if !reduceMotion {
                ConfettiView()
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            VStack(spacing: 22) {
                Spacer()
                star
                texts
                Spacer()
                buttons
            }
            .padding(24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .sensoryFeedback(.impact(weight: .heavy), trigger: starBounce)
        .onAppear(perform: start)
    }

    // MARK: Parts

    private var star: some View {
        ZStack {
            // Soft glow
            Circle()
                .fill(RadialGradient(colors: [.yellow.opacity(0.45), .clear],
                                     center: .center, startRadius: 10, endRadius: 140))
                .frame(width: 280, height: 280)

            SunRays(count: 14)
                .fill(LinearGradient(colors: [.yellow.opacity(0.55), .orange.opacity(0.05)],
                                     startPoint: .center, endPoint: .bottom))
                .frame(width: 260, height: 260)
                .rotationEffect(.degrees(raysTurning ? 360 : 0))

            Image(systemName: "star.fill")
                .font(.system(size: 120, weight: .bold))
                .foregroundStyle(LinearGradient(colors: [.yellow, .orange],
                                                startPoint: .top, endPoint: .bottom))
                .shadow(color: .orange.opacity(0.5), radius: 16, y: 6)
                .symbolEffect(.bounce, value: starBounce)
                .accessibilityHidden(true)
        }
        .scaleEffect(starShown ? 1 : (reduceMotion ? 1 : 0.1))
        .rotationEffect(.degrees(starShown || reduceMotion ? 0 : -60))
        .opacity(starShown ? 1 : 0)
    }

    private var texts: some View {
        VStack(spacing: 14) {
            Text("Tagestraining geschafft!")
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text("Alle \(wordCount) Wörter von heute sind gemeistert.")
                .font(.headline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                statChip("\(wordCount)", label: "Wörter", symbol: "checkmark.seal.fill", color: .green)
                statChip("\(minutesToday)", label: "Minuten", symbol: "clock.fill", color: .blue)
                statChip("\(sessionRight)", label: "Richtig", symbol: "hand.thumbsup.fill", color: .orange)
            }
            .padding(.top, 4)
        }
        .opacity(textShown ? 1 : 0)
        .offset(y: textShown || reduceMotion ? 0 : 24)
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button(action: onFinish) {
                Label("Fertig", systemImage: "star.fill")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)

            Button(action: onContinue) {
                Label("Weiter üben", systemImage: "arrow.right")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.large)
        .opacity(textShown ? 1 : 0)
    }

    private func statChip(_ value: String, label: String, symbol: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            Text(value)
                .font(.system(.title2, design: .rounded, weight: .bold))
                .contentTransition(.numericText())
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color.opacity(0.12)))
        .accessibilityElement(children: .combine)
    }

    // MARK: Animation

    private func start() {
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.3)) {
                starShown = true
                textShown = true
            }
            return
        }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.55)) {
            starShown = true
        }
        withAnimation(.easeOut(duration: 0.45).delay(0.35)) {
            textShown = true
        }
        withAnimation(.linear(duration: 18).repeatForever(autoreverses: false)) {
            raysTurning = true
        }
        // Bounce (with a haptic) once the star has landed.
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            starBounce += 1
        }
    }
}

/// Thin wedge-shaped rays around the centre, like a cartoon sunburst.
private struct SunRays: Shape {
    let count: Int

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        let halfWidth = Double.pi / Double(count * 2) * 0.55
        var path = Path()
        for index in 0..<count {
            let angle = Double(index) / Double(count) * 2 * .pi
            path.move(to: center)
            path.addLine(to: point(center, radius, angle - halfWidth))
            path.addLine(to: point(center, radius, angle + halfWidth))
            path.closeSubpath()
        }
        return path
    }

    private func point(_ center: CGPoint, _ radius: Double, _ angle: Double) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }
}

/// Falling confetti drawn with Canvas (cheap: one view for all pieces).
/// Each piece's position is a pure function of the elapsed time, so nothing is mutated per frame.
private struct ConfettiView: View {
    private struct Piece {
        let x: Double          // start position, 0...1 of the width
        let delay: Double      // seconds before it starts falling
        let fallTime: Double   // seconds to cross the screen
        let sway: Double       // horizontal wobble in points
        let swaySpeed: Double
        let spin: Double       // turns per second
        let width: Double
        let height: Double
        let color: Color
        let isCircle: Bool
    }

    private static let colors: [Color] = [Genus.der.color, Genus.die.color, Genus.das.color, .yellow, .orange]
    private static let duration = 6.0

    @State private var pieces: [Piece] = (0..<90).map { _ in
        Piece(x: .random(in: 0...1),
              delay: .random(in: 0...1.6),
              fallTime: .random(in: 2.4...4.2),
              sway: .random(in: 10...40),
              swaySpeed: .random(in: 1.5...3.5),
              spin: .random(in: 0.5...2) * (Bool.random() ? 1 : -1),
              width: .random(in: 6...11),
              height: .random(in: 9...16),
              color: ConfettiView.colors.randomElement() ?? .yellow,
              isCircle: Double.random(in: 0...1) < 0.25)
    }
    @State private var startDate = Date.now
    @State private var finished = false

    var body: some View {
        TimelineView(.animation(paused: finished)) { context in
            Canvas { canvas, size in
                let elapsed = context.date.timeIntervalSince(startDate)
                for piece in pieces {
                    let t = elapsed - piece.delay
                    guard t > 0 else { continue }
                    let progress = t / piece.fallTime
                    guard progress < 1.1 else { continue }
                    let y = -20 + progress * (size.height + 40)
                    let x = piece.x * size.width + sin(t * piece.swaySpeed) * piece.sway
                    var ctx = canvas
                    ctx.translateBy(x: x, y: y)
                    ctx.rotate(by: .radians(t * piece.spin * 2 * .pi))
                    // Squash the width to fake a 3D flip.
                    ctx.scaleBy(x: cos(t * piece.spin * 3), y: 1)
                    // Fade out near the bottom.
                    ctx.opacity = progress > 0.85 ? max(0, (1.1 - progress) / 0.25) : 1
                    let rect = CGRect(x: -piece.width / 2, y: -piece.height / 2,
                                      width: piece.width, height: piece.isCircle ? piece.width : piece.height)
                    let shape = piece.isCircle ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: 2)
                    ctx.fill(shape, with: .color(piece.color))
                }
            }
        }
        .task {
            // Stop redrawing once every piece has left the screen.
            try? await Task.sleep(for: .seconds(Self.duration))
            finished = true
        }
    }
}

#Preview {
    NavigationStack {
        Text("Lernkarte")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                DailyCelebrationView(wordCount: 100, minutesToday: 23, sessionRight: 41,
                                     onContinue: {}, onFinish: {})
            }
    }
}
