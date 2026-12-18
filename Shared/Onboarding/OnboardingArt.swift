import SwiftUI

// MARK: Welcome

struct WelcomeSubject: Hashable {
    let word: String
    let theme: Theme

    static let all = [
        WelcomeSubject(word: String(localized: "ideas."), theme: .ideas),
        WelcomeSubject(word: String(localized: "worries."), theme: .feelings),
        WelcomeSubject(word: String(localized: "projects."), theme: .work),
        WelcomeSubject(word: String(localized: "lessons."), theme: .learning),
        WelcomeSubject(word: String(localized: "recipes."), theme: .life),
    ]
}

/// A bloom of light that takes the color of whatever the headline is naming.
struct WelcomeHero: View {
    @Binding var subject: WelcomeSubject
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Bloom(theme: subject.theme).id(subject).transition(.opacity)
        }
        .accessibilityHidden(true)
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3.2))
                guard !Task.isCancelled else { return }
                let all = WelcomeSubject.all
                let next = all[((all.firstIndex(of: subject) ?? 0) + 1) % all.count]
                withAnimation(.smooth(duration: 0.9)) { subject = next }
            }
        }
    }
}

struct Bloom: View {
    let theme: Theme
    @State private var isOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let main = theme.color, side = theme.companion
        ZStack {
            Ellipse().fill(side.opacity(0.4)).frame(width: 440, height: 260).blur(radius: 60).offset(y: 50)
            // A wide arch that fades out below, like light coming over an edge.
            Ellipse()
                .fill(LinearGradient(
                    stops: [.init(color: main, location: 0.2), .init(color: main.opacity(0.6), location: 0.55), .init(color: side.opacity(0), location: 1)],
                    startPoint: .top, endPoint: .bottom
                ))
                .frame(width: 350, height: 250)
                .blur(radius: 34)
            Ellipse().fill(main.mix(with: .black, by: 0.3)).frame(width: 190, height: 62).blur(radius: 26).offset(y: -44)
            // A faint swirl turning slowly inside it.
            Circle()
                .fill(AngularGradient(colors: [.white.opacity(0), .white.opacity(0.34), main.opacity(0.5), .white.opacity(0)], center: .center))
                .frame(width: 190, height: 190)
                .blur(radius: 9)
                .mask { Circle().fill(RadialGradient(colors: [.black, .clear], center: .center, startRadius: 10, endRadius: 95)) }
                .rotationEffect(.degrees(isOpen ? 70 : -10))
                .offset(y: 22)
        }
        .scaleEffect(isOpen ? 1.05 : 0.95)
        .frame(width: 320, height: 320)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 5).repeatForever(autoreverses: true)) { isOpen = true }
        }
    }
}

// MARK: Ways in

/// A band of themes turning behind a sample note that is being captured.
struct CaptureHero: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    #if os(macOS)
    private static let bandWidth: CGFloat = 560, bandHeight: CGFloat = 440, bandOverhang: CGFloat = 0, cardWidth: CGFloat = 320
    #else
    // The band runs off both edges of the screen.
    private static let bandWidth = CGFloat.infinity, bandHeight: CGFloat = 400, bandOverhang: CGFloat = -24, cardWidth = CGFloat.infinity
    #endif

    var body: some View {
        ZStack {
            EdgeLight()
            TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion || scenePhase != .active)) { timeline in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                ThemeBand(turn: (time * 0.14).truncatingRemainder(dividingBy: .pi * 2))
            }
            .frame(maxWidth: Self.bandWidth)
            .frame(height: Self.bandHeight)
            .padding(.horizontal, Self.bandOverhang)
            SampleCapture().frame(maxWidth: Self.cardWidth)
        }
        .accessibilityElement()
        .accessibilityLabel("A note being captured, surrounded by the eight themes")
    }
}

private struct EdgeLight: View {
    #if os(macOS)
    private static let overhang: CGFloat = -24
    #else
    private static let overhang: CGFloat = -64
    #endif

    var body: some View {
        HStack {
            VStack(spacing: -10) {
                Ellipse().fill(Theme.work.color.opacity(0.5)).frame(width: 90, height: 150)
                Ellipse().fill(Theme.people.companion.opacity(0.7)).frame(width: 90, height: 130)
            }
            Spacer()
            VStack(spacing: -10) {
                Ellipse().fill(Theme.ideas.companion.opacity(0.7)).frame(width: 90, height: 150)
                Ellipse().fill(Theme.health.companion.opacity(0.8)).frame(width: 90, height: 130)
            }
        }
        .blur(radius: 34)
        .padding(.horizontal, Self.overhang)
    }
}

/// Tiles on the side of a tilted cylinder, so each one bends and narrows as it goes around.
private struct ThemeBand: View {
    let turn: Double
    private let tileCount = 16

    var body: some View {
        Canvas { context, size in
            let depth = 108.0, height = 74.0
            #if os(macOS)
            // A window has no edge for the band to run off, so the whole ring has to fit, tilt included.
            let radius = min(size.width * 0.6, (size.width / 2 - 46) / cos(15 * Double.pi / 180))
            #else
            let radius = size.width * 0.6
            #endif
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .degrees(-15))

            let span = Double.pi * 2 / Double(tileCount)
            let tiles = (0..<tileCount)
                .map { (theme: Theme.allCases[$0 % Theme.allCases.count], angle: Double($0) * span + turn) }
                .sorted { sin($0.angle) < sin($1.angle) }

            for tile in tiles {
                let start = tile.angle - span / 2 + 0.035, end = tile.angle + span / 2 - 0.035
                let edge = stride(from: 0.0, through: 1, by: 0.125).map { step -> CGPoint in
                    let angle = start + (end - start) * step
                    return CGPoint(x: cos(angle) * radius, y: sin(angle) * depth)
                }
                var path = Path()
                path.addLines(edge.map { CGPoint(x: $0.x, y: $0.y - height / 2) } + edge.reversed().map { CGPoint(x: $0.x, y: $0.y + height / 2) })
                path.closeSubpath()
                context.fill(path, with: .color(tile.theme.color))
                // A round-joined outline softens the corners.
                context.stroke(path, with: .color(tile.theme.color), style: StrokeStyle(lineWidth: 10, lineJoin: .round))

                let facing: Double = sin(tile.angle) < 0 ? 1 : -1
                var symbol = context
                symbol.concatenate(CGAffineTransform(
                    a: abs(sin(tile.angle)), b: facing * cos(tile.angle) * depth / radius, c: 0, d: 1,
                    tx: cos(tile.angle) * radius, ty: sin(tile.angle) * depth
                ))
                symbol.draw(Text(Image(systemName: tile.theme.symbol)).font(.system(size: 28, weight: .semibold)).foregroundStyle(.white), at: .zero)
            }
        }
    }
}

private struct SampleCapture: View {
    private struct Sample {
        let text: String
        let source: NoteSource
        let theme: Theme
    }

    private static let samples = [
        Sample(text: String(localized: "An app that looks after plants for people who forget"), source: .typed, theme: .ideas),
        Sample(text: String(localized: "Call Mom about the lemon tree and send her the lake photos"), source: .voice, theme: .people),
        Sample(text: String(localized: "Lecture 6. We remember stories better than lists"), source: .scan, theme: .learning),
    ]

    @State private var index = 0
    @State private var shown = 0
    @State private var isSorted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sample: Sample { Self.samples[index] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Hidden letters hold their place, so words never jump to the next line.
            Text("\(Text(sample.text.prefix(shown)))\(Text(sample.text.dropFirst(shown)).foregroundStyle(.clear))")
                .font(.system(size: 17))
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                ForEach([NoteSource.typed, .voice, .scan], id: \.self) { source in
                    Image(systemName: source.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(source == sample.source ? Color.black : .white)
                        .frame(width: 36, height: 36)
                        .background(source == sample.source ? Color.white : .white.opacity(0.14), in: .circle)
                }
                Spacer()
                HStack(spacing: 7) {
                    Circle().fill(sample.theme.color).frame(width: 9, height: 9)
                    Text(sample.theme.title).font(.system(size: 15, weight: .medium))
                }
                .padding(.horizontal, 13)
                .frame(height: 36)
                .background(.white.opacity(0.14), in: .capsule)
                .opacity(isSorted ? 1 : 0)
                .scaleEffect(isSorted ? 1 : 0.9, anchor: .trailing)
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(height: 140)
        .background {
            RoundedRectangle(cornerRadius: 24)
                .fill(LinearGradient(colors: [Color(white: 0.27), Color(white: 0.13)], startPoint: .top, endPoint: .bottom))
                .strokeBorder(.white.opacity(0.1))
                .shadow(color: .black.opacity(0.3), radius: 24, y: 16)
        }
        .task(id: reduceMotion) { await play() }
    }

    private func play() async {
        if reduceMotion {
            shown = sample.text.count
            isSorted = true
            return
        }
        do {
            while true {
                shown = 0
                isSorted = false
                try await Task.sleep(for: .milliseconds(350))
                while shown < sample.text.count {
                    shown += 1
                    try await Task.sleep(for: .milliseconds(32))
                }
                try await Task.sleep(for: .milliseconds(300))
                withAnimation(.snappy) { isSorted = true }
                try await Task.sleep(for: .seconds(2))
                withAnimation(.smooth(duration: 0.3)) {
                    shown = 0
                    isSorted = false
                    index = (index + 1) % Self.samples.count
                }
            }
        } catch {
            // The screen went away.
        }
    }
}
