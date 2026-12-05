import Foundation
import CoreGraphics

/// Tunable constants for the confetti simulation, kept as pure data so they're unit-testable
/// without a live SpriteKit scene.
enum ConfettiParams {
    /// Pieces/sec at intensity 1.0.
    static let baseSpawnRate: Double = 60
    /// Fall speed as a fraction of frame height per second (not fixed points/sec) — the fleet
    /// standard, so pieces reach a proportional depth into frame regardless of window height,
    /// and a fixed-point speed would leave pieces confined near the top on a taller window.
    /// Near-layer pieces draw from the fast half of this range, far-layer from the slow half.
    static let fallSpeedFractionRange: ClosedRange<Double> = 0.4...0.7
    /// Long-axis size before `aspectRatioRange` elongates one dimension. Near-layer pieces draw
    /// from the top half of this range, far-layer from the bottom half — the widened top end
    /// lets near-layer pieces occasionally reach ~30pt, matching the reference's big pink oval.
    static let pieceSizeRange: ClosedRange<CGFloat> = 8...30
    /// Elongation applied to both ellipses and rects — Apple's pieces read as stretched ovals
    /// and rectangles, not near-square/round.
    static let aspectRatioRange: ClosedRange<Double> = 1.4...2.0
    static let flutterAmplitude: CGFloat = 30
    static let flutterFrequencyRange: ClosedRange<Double> = 0.3...0.6
    static let tumbleRateRange: ClosedRange<Double> = (.pi / 2)...(.pi * 2)
    static let flipFrequencyRange: ClosedRange<Double> = 0.6...1.4

    /// Fraction of a piece's natural fall (0...1) at which it starts fading if it's still airborne
    /// when its own fall completes; reaching 1.0 means fully transparent. This is a *secondary*
    /// fade path — see `windDownFadeDuration` for the primary one that bounds the whole effect's
    /// tail regardless of any individual piece's fall progress.
    static let fadeStartFraction: Double = 0.9

    /// Once `windDown()` fires, every still-live piece fades to 0 within this many seconds,
    /// overriding its own fall-progress-based fade. Without this, a slow far-layer piece spawned
    /// right at the end of the emission window could still be near-full-alpha many seconds later
    /// (its natural fall, tied to screen height, can take longer than the whole effect should
    /// last) — Apple's confetti is completely gone well before that.
    static let windDownFadeDuration: TimeInterval = 1.2

    static let reduceMotionPieceCount = 30
    static let reduceMotionFallSpeed: Double = 60
    /// Reduce-motion pieces flutter and tumble at a fraction of the standard rates.
    static let reduceMotionMotionScale: Double = 0.35

    static func spawnRate(intensity: Double) -> Double {
        baseSpawnRate * intensity
    }

    static func spawnInterval(intensity: Double) -> TimeInterval {
        1.0 / max(spawnRate(intensity: intensity), 0.0001)
    }
}

enum ConfettiLayer: Sendable, Equatable {
    /// Larger, brighter, faster — closer to camera.
    case near
    /// Smaller, dimmer, slower — further from camera.
    case far
}

/// The randomized parameters for a single piece, generated once at spawn time. Kept as a value
/// type so the generator (`ConfettiSpawner`) is trivially testable for determinism.
struct ConfettiPieceSpawn: Sendable, Equatable {
    let shapeIsCircle: Bool
    let colorIndex: Int
    let layer: ConfettiLayer
    let size: CGFloat
    let aspectRatio: Double
    /// Frame-heights per second — multiply by the scene's height to get a points/sec speed.
    let fallSpeedFraction: Double
    let flutterFrequency: Double
    let flutterPhase: Double
    let tumbleRate: Double
    let tumblePhase: Double
    let flipFrequency: Double
    let flipPhase: Double
    /// 0...1 across the spawn edge's width.
    let startXFraction: Double
}

enum ConfettiSpawner {
    /// Draws a new piece's parameters from `random`. `paletteCount` is the number of colors the
    /// caller has available to index into with `colorIndex`.
    static func makePiece(random: RandomSource, palette paletteCount: Int) -> ConfettiPieceSpawn {
        let layer: ConfettiLayer = random.bool() ? .near : .far

        let sizeSpan = ConfettiParams.pieceSizeRange.upperBound - ConfettiParams.pieceSizeRange.lowerBound
        let sizeRange: ClosedRange<CGFloat> = layer == .near
            ? (ConfettiParams.pieceSizeRange.lowerBound + sizeSpan * 0.5)...ConfettiParams.pieceSizeRange.upperBound
            : ConfettiParams.pieceSizeRange.lowerBound...(ConfettiParams.pieceSizeRange.lowerBound + sizeSpan * 0.5)

        let speedSpan = ConfettiParams.fallSpeedFractionRange.upperBound - ConfettiParams.fallSpeedFractionRange.lowerBound
        let speedRange: ClosedRange<Double> = layer == .near
            ? (ConfettiParams.fallSpeedFractionRange.lowerBound + speedSpan * 0.5)...ConfettiParams.fallSpeedFractionRange.upperBound
            : ConfettiParams.fallSpeedFractionRange.lowerBound...(ConfettiParams.fallSpeedFractionRange.lowerBound + speedSpan * 0.5)

        return ConfettiPieceSpawn(
            shapeIsCircle: random.bool(probability: 0.42),
            colorIndex: random.int(in: 0...max(paletteCount - 1, 0)),
            layer: layer,
            size: random.cgFloat(in: sizeRange),
            aspectRatio: random.double(in: ConfettiParams.aspectRatioRange),
            fallSpeedFraction: random.double(in: speedRange),
            flutterFrequency: random.double(in: ConfettiParams.flutterFrequencyRange),
            flutterPhase: random.double(in: 0...(2 * .pi)),
            tumbleRate: random.double(in: ConfettiParams.tumbleRateRange) * (random.bool() ? 1 : -1),
            tumblePhase: random.double(in: 0...(2 * .pi)),
            flipFrequency: random.double(in: ConfettiParams.flipFrequencyRange),
            flipPhase: random.double(in: 0...(2 * .pi)),
            startXFraction: random.double(in: 0...1)
        )
    }
}

/// Pure per-frame motion functions — all `t: TimeInterval -> CGFloat`/`Double` so they can be
/// unit tested at known instants without stepping a scene.
enum ConfettiMotion {
    /// Horizontal drift in points.
    static func flutterOffset(elapsed: TimeInterval, amplitude: CGFloat, frequency: Double, phase: Double) -> CGFloat {
        amplitude * CGFloat(sin(2 * .pi * frequency * elapsed + phase))
    }

    /// Continuous rotation in radians, wrapped to `-2π...2π` so it never grows unbounded.
    static func tumbleRotation(elapsed: TimeInterval, rate: Double, phase: Double) -> CGFloat {
        CGFloat((rate * elapsed + phase).truncatingRemainder(dividingBy: 2 * .pi))
    }

    /// `xScale` multiplier that carries a piece through zero and negative — the classic "flat
    /// paper flip" trick that reads as catching the light as it tumbles.
    static func flipScale(elapsed: TimeInterval, frequency: Double, phase: Double) -> CGFloat {
        CGFloat(sin(2 * .pi * frequency * elapsed + phase))
    }

    /// 0...1 progress through a piece's fall, given how long it's been falling and its total
    /// fall duration.
    static func fallProgress(elapsed: TimeInterval, fallDuration: TimeInterval) -> Double {
        guard fallDuration > 0 else { return 1 }
        return min(max(elapsed / fallDuration, 0), 1)
    }

    /// Alpha for a piece at a given fall `progress` — opaque until `fadeStartFraction`, then
    /// smoothsteps to 0. This is the *natural* per-piece fade; `windDownAlpha` below layers a
    /// second, time-bounded fade on top of it once the effect starts winding down.
    static func fadeAlpha(progress: Double, fadeStartFraction: Double = ConfettiParams.fadeStartFraction) -> Double {
        guard progress > fadeStartFraction else { return 1 }
        let t = (progress - fadeStartFraction) / (1 - fadeStartFraction)
        return 1 - Easing.smoothstep(min(max(t, 0), 1))
    }

    /// Multiplier that forces every airborne piece to finish fading within `duration` seconds of
    /// wind-down starting, regardless of its own fall progress. Combine with `fadeAlpha` via
    /// `min` so a piece that's already mostly faded naturally doesn't un-fade.
    static func windDownAlpha(windDownElapsed: TimeInterval, duration: TimeInterval = ConfettiParams.windDownFadeDuration) -> Double {
        guard duration > 0 else { return 0 }
        return 1 - Easing.smoothstep(min(max(windDownElapsed / duration, 0), 1))
    }
}
