import SwiftUI

/// The Frankly mark: a monoline "f" with the brand's green full stop, on an ink tile.
/// Same geometry as `components/Logo.tsx` and `/favicon.svg` (a 32-unit square).
struct Mark: View {
    var size: CGFloat = 32

    var body: some View {
        Canvas { context, canvas in
            let s = canvas.width / 32
            let tile = Path(roundedRect: CGRect(x: 0, y: 0, width: 32 * s, height: 32 * s), cornerRadius: 9 * s, style: .continuous)
            context.fill(tile, with: .color(.ink))

            var stem = Path()
            stem.move(to: CGPoint(x: 13.1 * s, y: 24 * s))
            stem.addLine(to: CGPoint(x: 13.1 * s, y: 13 * s))
            // c0-3.1 2.3-4.7 4.8-3.9, relative to (13.1, 13)
            stem.addCurve(
                to: CGPoint(x: 17.9 * s, y: 9.1 * s),
                control1: CGPoint(x: 13.1 * s, y: 9.9 * s),
                control2: CGPoint(x: 15.4 * s, y: 8.3 * s)
            )
            var bar = Path()
            bar.move(to: CGPoint(x: 8.7 * s, y: 15.2 * s))
            bar.addLine(to: CGPoint(x: 18.7 * s, y: 15.2 * s))
            let stroke = StrokeStyle(lineWidth: 3 * s, lineCap: .round)
            context.stroke(stem, with: .color(.paper), style: stroke)
            context.stroke(bar, with: .color(.paper), style: stroke)

            let dot = Path(ellipseIn: CGRect(x: (22.5 - 2.4) * s, y: (23 - 2.4) * s, width: 4.8 * s, height: 4.8 * s))
            context.fill(dot, with: .color(.markDot))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Mark + lowercase name: the lockup.
struct Wordmark: View {
    var size: CGFloat = 25

    var body: some View {
        HStack(spacing: 8) {
            Mark(size: (size * 1.1).rounded())
            Text("frankly")
                .font(.display(size, .bold, relativeTo: .title))
                .tracking(-size * 0.02)
                .foregroundStyle(Color.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Frankly")
    }
}

// MARK: - Mood

extension Mood {
    /// `unknown` has no colour of its own: no claim is being made, so it stays neutral.
    var color: Color {
        switch self {
        case .go: .go
        case .wait: .wait
        case .over: .over
        case .unknown: .muted
        }
    }

    var soft: Color {
        switch self {
        case .go: .goSoft
        case .wait: .waitSoft
        case .over: .overSoft
        case .unknown: .surface2
        }
    }

    /// Same words as `moodLabel` in `frontend/src/lib/mood.ts`.
    var label: String {
        switch self {
        case .go: "on track"
        case .wait: "ease off"
        case .over: "over"
        case .unknown: "set up"
        }
    }
}

/// The "living interface": a soft glow behind everything, tinted to the day's mood —
/// calm green on track, warm amber when stretched, a quiet ember when over. Three layers
/// cross-fade (1.8s) so a change melts in, and the whole field drifts slowly (32s).
///
/// Reads the server's mood from `DailyStore`, the same value the note card shows, so the
/// glow and the chip can never disagree. `unknown` shows the green layer, as on the web
/// (`:root:not([data-mood])`).
struct AmbientField: View {
    let mood: Mood
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                layer(.go, strength: 0.20, geo: geo).opacity(mood == .go || mood == .unknown ? 1 : 0)
                layer(.wait, strength: 0.22, geo: geo).opacity(mood == .wait ? 1 : 0)
                layer(.over, strength: 0.24, geo: geo).opacity(mood == .over ? 1 : 0)
            }
            .animation(.frankly(1.8), value: mood)
            .scaleEffect(drift ? 1.1 : 1.03)
            .offset(x: drift ? geo.size.width * 0.02 : -geo.size.width * 0.02,
                    y: drift ? geo.size.height * 0.015 : -geo.size.height * 0.01)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 32).repeatForever(autoreverses: true)) { drift = true }
        }
    }

    private func layer(_ color: Color, strength: Double, geo: GeometryProxy) -> some View {
        let w = geo.size.width * 1.5
        let h = geo.size.height * 1.5
        let glow = color.opacity(strength)
        return ZStack {
            RadialGradient(colors: [glow, .clear], center: UnitPoint(x: 0.16, y: 0.14), startRadius: 0, endRadius: max(w, h) * 0.38 * 0.6)
            RadialGradient(colors: [glow, .clear], center: UnitPoint(x: 0.88, y: 0.86), startRadius: 0, endRadius: max(w, h) * 0.42 * 0.62)
        }
        .frame(width: w, height: h)
        .position(x: geo.size.width / 2, y: geo.size.height / 2)
    }
}

/// The paper background with the ambient glow over it: every signed-in screen's floor.
struct PaperBackground: View {
    var mood: Mood = .unknown

    var body: some View {
        ZStack {
            Color.paper.ignoresSafeArea()
            AmbientField(mood: mood)
        }
    }
}
