import SwiftUI

extension Theme {
    /// One fixed color per theme, stepped separately for light and dark.
    var color: Color {
        switch self {
        case .work: Color(light: 0x257DE0, dark: 0x338CED)
        case .people: Color(light: 0xF47230, dark: 0xE76624)
        case .health: Color(light: 0x00B894, dark: 0x00A888)
        case .money: Color(light: 0xF2A600, dark: 0xD28E05)
        case .feelings: Color(light: 0xEE7FAC, dark: 0xE24D8B)
        case .life: Color(light: 0x008A17, dark: 0x0AAC23)
        case .ideas: Color(light: 0x6A4CE2, dark: 0x9887EF)
        case .learning: Color(light: 0xEC4647, dark: 0xEB6263)
        }
    }

    /// The second color in a theme's light field, so it reads as light rather than a flat tint.
    var companion: Color {
        switch self {
        case .work: Color(light: 0x8FD3F4, dark: 0x2BA7C9)
        case .people: Color(light: 0xFFC36B, dark: 0xD98A1F)
        case .health: Color(light: 0x9BE7F0, dark: 0x1C8FB0)
        case .money: Color(light: 0xFFD9A0, dark: 0xB8611B)
        case .feelings: Color(light: 0xFFB59E, dark: 0xB04A6E)
        case .life: Color(light: 0xC6E36A, dark: 0x6C9A1E)
        case .ideas: Color(light: 0xE3A6F5, dark: 0xB356C9)
        case .learning: Color(light: 0xFFAE8A, dark: 0xC4562C)
        }
    }
}

/// Slow-moving light in a theme's colors. This is the only place the app uses strong color:
/// it always stands for what a thought is about.
struct ThemeField: View {
    let theme: Theme?
    var isAnimated = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !isAnimated || scenePhase != .active)) { timeline in
            let time = reduceMotion || !isAnimated ? 2 : timeline.date.timeIntervalSinceReferenceDate
            MeshGradient(width: 3, height: 3, points: Self.points(at: time), colors: colors)
        }
        .accessibilityHidden(true)
    }

    private var colors: [Color] {
        let paper = Color.card
        guard let theme else {
            let ink = Color.primary
            return [paper, paper, paper.mix(with: ink, by: 0.06), paper, paper.mix(with: ink, by: 0.05), paper.mix(with: ink, by: 0.14),
                    paper, paper.mix(with: ink, by: 0.08), paper.mix(with: ink, by: 0.2)]
        }
        let main = theme.color, side = theme.companion
        // Pale where the words sit, strongest toward the lower trailing corner.
        return [
            paper.mix(with: side, by: 0.14), paper.mix(with: side, by: 0.3), paper.mix(with: main, by: 0.34),
            paper.mix(with: side, by: 0.22), paper.mix(with: main, by: 0.36), paper.mix(with: side, by: 0.62),
            paper.mix(with: main, by: 0.3), paper.mix(with: side, by: 0.66), paper.mix(with: main, by: 0.72),
        ]
    }

    private static func points(at time: TimeInterval) -> [SIMD2<Float>] {
        func drift(_ speed: Double, _ phase: Double, _ amount: Double) -> Float { Float(sin(time * speed + phase) * amount) }
        return [
            [0, 0], [0.5 + drift(0.31, 0, 0.12), 0], [1, 0],
            [0, 0.5 + drift(0.27, 1, 0.12)], [0.5 + drift(0.37, 2, 0.16), 0.5 + drift(0.29, 3, 0.14)], [1, 0.5 + drift(0.33, 4, 0.14)],
            [0, 1], [0.5 + drift(0.23, 5, 0.14), 1], [1, 1],
        ]
    }
}

/// The small marker that ties a row to its theme. Always sits next to the theme's name or is described aloud.
struct ThemeDot: View {
    let theme: Theme

    var body: some View {
        Circle().fill(theme.color).frame(width: 8, height: 8).accessibilityHidden(true)
    }
}
