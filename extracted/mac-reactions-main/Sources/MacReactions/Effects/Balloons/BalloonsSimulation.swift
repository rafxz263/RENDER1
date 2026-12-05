import Foundation
import CoreGraphics

/// Tunable constants for the balloon simulation, kept as pure data so they're unit-testable
/// without a live SpriteKit scene.
enum BalloonsParams {
    /// Balloon count at intensity 1.0 lands in the reference's observed 12-16 range.
    static let baseCountRange: ClosedRange<Int> = 12...16
    /// Reference frame comparison (QA/reference/frames/balloons/09.png and 11.png, effect-elapsed
    /// ~3.5s and ~4.5s) shows almost the whole flock already gone by 3.5s and the frame fully
    /// clear by 4.5s. Even a 1.5s window left a visible cluster still mid-frame at 3.5s in
    /// capture comparison — tightened further so nearly the whole flock spawns in one dense burst
    /// (matching how full the frame already reads by t=2s in the reference), leaving the speed
    /// range's full budget for the rise itself.
    static let spawnWindow: TimeInterval = 0.8
    /// Rise speed as a fraction of scene height per second, not a fixed pt/s — a balloon crosses
    /// a given fraction of *whatever* window it's in at the same rate, so the rise envelope holds
    /// (and the engine's post-windDown grace timeout stays comfortably clear) at any window size.
    /// Floor nudged up from the requested ~0.22 to 0.28: at 0.22, the slowest balloon at the
    /// largest scale (1.15x) takes ~5.6s to merely cross the screen — before any spawn delay —
    /// which alone exceeds the ~5.5s exit target, so 0.22 and the target can't both hold at the
    /// extreme tail. 0.28 keeps that same worst-case combination under budget.
    static let speedFractionRange: ClosedRange<Double> = 0.28...0.4
    static let scaleRange: ClosedRange<CGFloat> = 0.7...1.15
    static let swayAmplitudeRange: ClosedRange<CGFloat> = 15...25
    static let swayFrequencyRange: ClosedRange<Double> = 0.3...0.5
    /// Tilt in radians; kept a fraction of a degree range so it reads as a lean, not a spin.
    static let tiltAmplitudeRange: ClosedRange<Double> = 0.05...0.12

    static let reduceMotionCount = 5
    /// Well below `speedFractionRange` for a visibly calmer float.
    static let reduceMotionSpeedFraction: Double = 0.13
    static let reduceMotionStagger: TimeInterval = 0.3

    /// Balloons below this scale read as further away: dimmer and drawn behind the rest.
    static let depthScaleThreshold: CGFloat = 0.9
    static let backLayerAlpha: Double = 0.78

    /// Interpolates through the reference's two observed anchor points — 8 balloons at 0.5x
    /// intensity, 24 at 2x — landing in `baseCountRange` at the default 1x.
    static func balloonCount(intensity: Double) -> Int {
        let clamped = min(max(intensity, 0.25), 2.0)
        let value = 8 + (24 - 8) * (clamped - 0.5) / (2.0 - 0.5)
        return max(Int(value.rounded()), 1)
    }
}

/// The randomized parameters for a single balloon, generated once when the spawn schedule is
/// built. Kept as a value type so `BalloonsSpawner` is trivially testable for determinism.
struct BalloonSpawn: Sendable, Equatable {
    let colorIndex: Int
    let scale: CGFloat
    /// Fraction of scene height risen per second — resolve to an absolute pt/s with
    /// `BalloonsMotion.resolvedSpeed(speedFraction:sceneHeight:)` once the scene size is known.
    let speedFraction: Double
    let spawnDelay: TimeInterval
    /// 0...1 across the bottom edge's width.
    let startXFraction: Double
    let swayAmplitude: CGFloat
    let swayFrequency: Double
    let swayPhase: Double
    let tiltAmplitude: Double

    /// Smaller balloons read as further away — dimmer and drawn behind the rest, without any
    /// actual camera-depth simulation.
    var isBackLayer: Bool { scale < BalloonsParams.depthScaleThreshold }
}

enum BalloonsSpawner {
    /// Builds the full spawn schedule for a play up front, stratifying `spawnDelay` into one bin
    /// per balloon across the spawn window so they stagger evenly instead of clumping — matching
    /// the reference's steady rising stream. Reduce-motion ignores the window in favor of a fixed
    /// per-balloon stagger, since it's a much smaller, deliberately slower burst.
    static func makeSchedule(count: Int, random: RandomSource, paletteCount: Int, reduceMotion: Bool) -> [BalloonSpawn] {
        guard count > 0 else { return [] }
        let binWidth = BalloonsParams.spawnWindow / Double(count)

        return (0..<count).map { index in
            let spawnDelay = reduceMotion
                ? TimeInterval(index) * BalloonsParams.reduceMotionStagger
                : Double(index) * binWidth + random.double(in: 0...max(binWidth, 0.0001))

            return BalloonSpawn(
                colorIndex: random.int(in: 0...max(paletteCount - 1, 0)),
                scale: reduceMotion ? 1 : random.cgFloat(in: BalloonsParams.scaleRange),
                speedFraction: reduceMotion ? BalloonsParams.reduceMotionSpeedFraction : random.double(in: BalloonsParams.speedFractionRange),
                spawnDelay: spawnDelay,
                startXFraction: random.double(in: 0...1),
                swayAmplitude: reduceMotion ? 0 : random.cgFloat(in: BalloonsParams.swayAmplitudeRange),
                swayFrequency: reduceMotion ? 0 : random.double(in: BalloonsParams.swayFrequencyRange),
                swayPhase: random.double(in: 0...(2 * .pi)),
                tiltAmplitude: reduceMotion ? 0 : random.double(in: BalloonsParams.tiltAmplitudeRange)
            )
        }
    }
}

/// Pure per-frame motion functions — all `t: TimeInterval -> CGFloat`/`Double` so they can be
/// unit tested at known instants without stepping a scene.
enum BalloonsMotion {
    /// Vertical rise since spawn, in points. Constant speed, no easing — the reference reads as a
    /// steady float, not an accelerating launch.
    static func riseY(startY: CGFloat, elapsed: TimeInterval, speed: Double) -> CGFloat {
        startY + CGFloat(speed * elapsed)
    }

    /// Resolves a dimensionless `speedFraction` (of scene height per second) into an absolute
    /// pt/s rise speed for a given scene height. Crossing time (`sceneHeight / resolvedSpeed`)
    /// works out to `1 / speedFraction` regardless of `sceneHeight`, which is what keeps the rise
    /// envelope from drifting between a small QA window and a tall production one.
    static func resolvedSpeed(speedFraction: Double, sceneHeight: CGFloat) -> Double {
        speedFraction * Double(sceneHeight)
    }

    /// Horizontal pendulum sway offset in points.
    static func swayOffsetX(elapsed: TimeInterval, amplitude: CGFloat, frequency: Double, phase: Double) -> CGFloat {
        amplitude * CGFloat(sin(2 * .pi * frequency * elapsed + phase))
    }

    /// Tilt in radians, phase-locked to the sway's velocity (the cosine of the same argument) so
    /// the balloon leans into whichever direction it's currently swinging, like a pendulum.
    static func tiltRotation(elapsed: TimeInterval, amplitude: Double, frequency: Double, phase: Double) -> CGFloat {
        CGFloat(amplitude * cos(2 * .pi * frequency * elapsed + phase))
    }

    /// Whether a balloon centered at `y` with half-height `halfHeight` has fully cleared the top
    /// of a `sceneHeight`-tall scene — no part of it still visible.
    static func hasExitedTop(y: CGFloat, halfHeight: CGFloat, sceneHeight: CGFloat) -> Bool {
        y - halfHeight > sceneHeight
    }
}
