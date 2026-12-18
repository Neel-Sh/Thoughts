import SwiftUI

/// A glass ball with folded petals of color inside, bent by the glass. Warm until it knows what a thought
/// is about, then that theme's color.
///
/// `level`, from 0 to 1, is how loud a voice is: the ball swells, glows and throws light around itself.
/// `isBusy` turns it faster while something is being worked out.
struct ThoughtOrb: View {
    let theme: Theme?
    var size: CGFloat = 188
    var level: Double = 0
    var isBusy = false
    @State private var start = Date.now
    @State private var motion = OrbMotion()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    private var main: Color { theme?.color ?? Color(light: 0xFF5E62, dark: 0xF2575C) }
    private var side: Color { theme?.companion ?? Color(light: 0xFFB199, dark: 0xF09A80) }
    /// Room for the surface to move beyond the ball's own outline.
    private var canvas: CGFloat { size * 1.16 }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || scenePhase != .active)) { timeline in
            let pose = reduceMotion ? OrbMotion.Pose() : motion.pose(at: timeline.date, level: level, isBusy: isBusy)
            // Counted from zero: the shader works in single precision.
            let time = reduceMotion ? 8 : timeline.date.timeIntervalSince(start) + 8
            ZStack {
                VoiceGlow(main: main, side: side, size: size, pose: pose)
                GroundLight(main: main, size: size).scaleEffect(x: 1 + pose.level * 0.1)
                ZStack {
                    Rectangle().fill(.white).colorEffect(ShaderLibrary.glassOrb(
                        .float2(canvas, canvas), .float(size / 2 - 1), .image(Image("OrbTexture")),
                        .float(time), .float(pose.turn), .float(pose.level),
                        .color(main), .color(side), .color(Color.page), .float(colorScheme == .dark ? 1 : 0)
                    ))
                    .frame(width: canvas, height: canvas)
                    .id(theme)
                    .transition(.opacity)
                }
                .scaleEffect(1 + pose.level * 0.14)
            }
            .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Carries the ball smoothly from frame to frame. Loudness arrives in uneven steps; this rises to meet it
/// quickly and lets go slowly, the way a meter does. It isn't observed: the timeline already redraws every frame.
private final class OrbMotion {
    struct Pose {
        var level = 0.0
        /// Follows the level more slowly, so the light trails behind the ball.
        var glow = 0.0
        var turn = 0.4
    }

    private var current = Pose()
    private var last: Date?

    func pose(at date: Date, level target: Double, isBusy: Bool) -> Pose {
        let elapsed = min(max(date.timeIntervalSince(last ?? date), 0), 0.1)
        last = date
        func follow(_ value: Double, rise: Double, fall: Double) -> Double {
            value + (target - value) * (1 - exp(-elapsed * (target > value ? rise : fall)))
        }
        current.level = follow(current.level, rise: 16, fall: 5)
        current.glow = follow(current.glow, rise: 7, fall: 2.2)
        current.turn += elapsed * (0.05 + current.glow * 0.5 + (isBusy ? 0.55 : 0))
        return current
    }
}

/// Light a voice throws around the ball. Nothing is drawn while it's quiet.
private struct VoiceGlow: View {
    let main: Color
    let side: Color
    let size: CGFloat
    let pose: OrbMotion.Pose

    var body: some View {
        if pose.glow > 0.005 {
            let reach = size * (0.72 + pose.glow * 0.32)
            Circle()
                .fill(RadialGradient(
                    stops: [
                        .init(color: main.opacity(0.5), location: 0.45), .init(color: side.opacity(0.26), location: 0.68),
                        .init(color: side.opacity(0), location: 1),
                    ],
                    center: .center, startRadius: 0, endRadius: reach
                ))
                .frame(width: reach * 2, height: reach * 2)
                .opacity(min(pose.glow * 1.3, 1))
        }
    }
}

/// The shadow under a glass ball isn't only gray: light passes through and pools in its color.
private struct GroundLight: View {
    let main: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            Ellipse().fill(.black.opacity(0.14)).frame(width: size * 0.7, height: size * 0.1)
                .blur(radius: size * 0.05).offset(y: size * 0.56)
            Ellipse().fill(main.mix(with: .white, by: 0.25).opacity(0.65)).frame(width: size * 0.36, height: size * 0.05)
                .blur(radius: size * 0.03).offset(x: size * 0.04, y: size * 0.55)
        }
    }
}
