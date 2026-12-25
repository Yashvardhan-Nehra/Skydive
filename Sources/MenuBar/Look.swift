import Core
import SwiftUI

/// The look of the panel. It is dark over every app, so its light is easy to see from the corner of an eye.
enum Look {
    static let width: CGFloat = 440
    static let radius: CGFloat = 25
    static let padding: CGFloat = 13
    static let lightSize: CGFloat = 38

    static let dusk = NSColor(srgbRed: 0.137, green: 0.118, blue: 0.212, alpha: 1)
    static let paper = NSColor(srgbRed: 0.965, green: 0.953, blue: 1, alpha: 1)

    /// The person's own words are set like a quote, so they never look like something the app says.
    static func spoken(_ size: CGFloat) -> Font { .system(size: size, design: .serif) }
}

extension Color {
    static let dusk = Color(nsColor: Look.dusk)
    static let paper = Color(nsColor: Look.paper)
}

/// The panel's one lamp. Its colour says what is going on, and while the microphone is on it moves with the voice.
struct Light: View {
    enum Kind: Equatable { case status(AppStatus), question, typing }

    let kind: Kind
    /// How loud the last moments were, from 0 to 1, newest first.
    let voice: [Double]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.35)).scaleEffect(1 + 0.42 * halo)
            Circle().fill(tint)
            sign.foregroundStyle(Color.dusk).font(.system(size: 17, weight: .bold))
        }
        .frame(width: Look.lightSize, height: Look.lightSize)
        .animation(reduceMotion ? nil : .linear(duration: 0.08), value: voice)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: tint)
        .accessibilityHidden(true)
    }

    private var tint: Color { if case .status(let status) = kind { status.tint } else { .paper } }

    private var halo: Double {
        if case .status(.listening) = kind, !reduceMotion { voice.first ?? 0 } else { 0 }
    }

    @ViewBuilder private var sign: some View {
        switch kind {
        case .question: Image(systemName: "questionmark")
        case .typing: Image(systemName: "keyboard.fill").font(.system(size: 15))
        case .status(let status):
            switch status {
            case .listening: Bars(heights: [2, 1, 0, 1, 2].map { voice.indices.contains($0) ? voice[$0] : 0 })
            case .readingScreen, .thinking(_, leavesMac: true):
                Image(systemName: status.symbol).symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
            case .thinking, .acting, .idle: ripple
            case .done, .answer: Image(systemName: "checkmark")
            case .problem: Image(systemName: "exclamationmark")
            }
        }
    }

    private var ripple: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { moment in
            let time = reduceMotion ? 0 : moment.date.timeIntervalSinceReferenceDate
            Bars(heights: (0..<5).map { 0.45 + 0.4 * sin(time * 7 - Double($0) * 1.1) })
        }
    }
}

private struct Bars: View {
    let heights: [Double]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(heights.indices, id: \.self) { index in
                Capsule().frame(width: 3, height: 4 + 16 * min(max(heights[index], 0), 1))
            }
        }
    }
}

/// Bright for the button that makes something happen, quiet for the way out.
struct PanelButton: ButtonStyle {
    var isBright = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isBright ? Color.dusk : .paper)
            .padding(.horizontal, 13)
            .frame(minHeight: 28)
            .background(Color.paper.opacity(isBright ? 1 : 0.14), in: .capsule)
            .overlay { if contrast == .increased { Capsule().strokeBorder(Color.paper) } }
            .contentShape(.capsule)
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
    }
}
