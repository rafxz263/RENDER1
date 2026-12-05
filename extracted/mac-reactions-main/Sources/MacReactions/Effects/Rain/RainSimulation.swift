import Foundation
import CoreGraphics

/// Tunable constants for the rain simulation, kept as pure data so they're unit-testable without
/// a live SpriteKit scene.
enum RainParams {
    /// Consistent lean off vertical, in degrees. One value is drawn per play (not per streak) so
    /// the whole curtain tilts the same way, matching the reference clip.
    static let angleDegreesRange: ClosedRange<Double> = 5...8

    /// Bands are density variation, not exclusive streams: at the 1280pt QA size they matched
    /// Apple's clip, but on a full display distinct curtains read as "5 streams with gaps"
    /// (Gordon's feedback), so bands are wide and a third of spawns land anywhere.
    static let bandCount = 5
    static let bandWidthRange: ClosedRange<Double> = 160...260
    static let bandDriftSpeedRange: ClosedRange<Double> = 3...9
    /// Fraction of spawns that ignore band bias entirely. High enough that the space between
    /// curtains still rains, just lighter — bands become texture rather than structure.
    static let unbandedSpawnProbability = 0.32

    /// Elapsed-time window (from `begin()`) during which birth rate holds at full strength.
    static let steadyDuration: TimeInterval = 4
    /// Trailing window across which birth rate ramps from full to zero, so the rain visibly
    /// passes instead of cutting off mid-curtain.
    static let taperDuration: TimeInterval = 1

    /// Fraction of the frame height, measured from the bottom, over which streaks fade out. No
    /// splash or floor — they simply dissolve before reaching it.
    static let bottomFadeFraction: Double = 0.15

    static let dimAlpha: CGFloat = 0.06
    static let dimFadeInDuration: TimeInterval = 0.6
    static let dimFadeOutDuration: TimeInterval = 0.6

    static let reduceMotionSpeedScale: Double = 0.5
    /// Reduce-motion is sparse light drizzle, not a scaled-down storm — birth rate drops far more
    /// than the speed does.
    static let reduceMotionRateScale: Double = 0.12
}

/// One of the near/mid/far depth bands: nearer streaks are longer, faster, wider, and more
/// opaque, matching how motion blur reads at different distances from camera.
enum RainLayer: CaseIterable, Sendable, Hashable {
    case near, mid, far

    /// Streaks/sec at intensity 1. The near layer dominates since it's what draws the eye; far
    /// fills in background density without competing for attention. The reference clip reads as
    /// a dense, near-solid curtain within the banded regions — reaching that with sprite count
    /// alone would tank frame rate, so length is also pushed well past a single streak's "natural"
    /// size (see `lengthRange`) to cover more of the curtain per sprite.
    var baseBirthRate: Double {
        switch self {
        case .near: return 220
        case .mid: return 170
        case .far: return 125
        }
    }

    var speedRange: ClosedRange<Double> {
        switch self {
        case .near: return 1150...1400
        case .mid: return 1000...1200
        case .far: return 900...1050
        }
    }

    /// Deliberately longer than a single raindrop's natural streak — a big share of the density
    /// win comes from covering more vertical pixels per sprite rather than from raw count, which
    /// is cheaper on frame rate than a proportional spawn-rate increase would be.
    var lengthRange: ClosedRange<CGFloat> {
        switch self {
        case .near: return 75...115
        case .mid: return 58...88
        case .far: return 42...66
        }
    }

    /// Grey streaks read against both light and dark backdrops (they darken a light wall, lighten
    /// a dark one); near is widened well past a hairline so it reads as weight, not a hint.
    var widthRange: ClosedRange<CGFloat> {
        switch self {
        case .near: return 3.0...5.0
        case .mid: return 2.2...3.2
        case .far: return 1.6...2.4
        }
    }

    var opacityRange: ClosedRange<Double> {
        switch self {
        case .near: return 0.50...0.65
        case .mid: return 0.42...0.55
        case .far: return 0.35...0.48
        }
    }

    var zPosition: CGFloat {
        switch self {
        case .near: return 3
        case .mid: return 2
        case .far: return 1
        }
    }

    /// Cache key suffix for this layer's streak texture — every streak in a layer shares one
    /// texture (stretched to fit via `SKSpriteNode.size`) so the pool never mints one texture per
    /// streak.
    var textureKey: String {
        switch self {
        case .near: return "near"
        case .mid: return "mid"
        case .far: return "far"
        }
    }
}

/// A vertical curtain of concentrated streak density. Position/width are seeded once at
/// `begin()`; `advanced(by:)` drifts the band slowly and wraps it back onto the visible width so
/// bands never permanently vacate the frame.
struct RainBand: Sendable, Equatable {
    var centerX: Double
    let width: Double
    /// Points/sec, signed — direction is fixed per band for the life of the play.
    let driftSpeed: Double

    func advanced(by deltaTime: TimeInterval, sceneWidth: Double) -> RainBand {
        guard sceneWidth > 0 else { return self }
        var next = centerX + driftSpeed * deltaTime
        // Wrap with slack equal to the band's own width so it re-enters before fully vanishing.
        let slack = width
        if next < -slack { next += sceneWidth + slack * 2 }
        if next > sceneWidth + slack { next -= sceneWidth + slack * 2 }
        return RainBand(centerX: next, width: width, driftSpeed: driftSpeed)
    }
}

enum RainBandLayout {
    static func makeBands(random: RandomSource, sceneWidth: Double) -> [RainBand] {
        guard sceneWidth > 0 else { return [] }
        let slot = sceneWidth / Double(RainParams.bandCount)
        return (0..<RainParams.bandCount).map { index in
            let slotCenter = slot * (Double(index) + 0.5)
            let jitter = random.double(in: -slot * 0.25...slot * 0.25)
            let driftMagnitude = random.double(in: RainParams.bandDriftSpeedRange)
            return RainBand(
                centerX: slotCenter + jitter,
                width: random.double(in: RainParams.bandWidthRange),
                driftSpeed: random.bool() ? driftMagnitude : -driftMagnitude
            )
        }
    }

    /// Draws an x position biased into one of `bands` (weighted by band width), with a small
    /// chance of an unbanded streak so the curtains read as organic rather than a fixed grid of
    /// gaps.
    static func spawnX(bands: [RainBand], random: RandomSource, sceneWidth: Double) -> Double {
        guard !bands.isEmpty, sceneWidth > 0 else {
            return random.double(in: 0...max(sceneWidth, 1))
        }
        guard !random.bool(probability: RainParams.unbandedSpawnProbability) else {
            return random.double(in: 0...sceneWidth)
        }
        let totalWidth = bands.reduce(0) { $0 + $1.width }
        var pick = random.double(in: 0...max(totalWidth, 0.0001))
        let band = bands.first { candidate in
            if pick <= candidate.width { return true }
            pick -= candidate.width
            return false
        } ?? bands[bands.count - 1]
        return random.double(in: (band.centerX - band.width / 2)...(band.centerX + band.width / 2))
    }
}

/// Randomized parameters for a single streak, drawn once at spawn time. A value type so
/// `RainSpawner` is trivially testable for determinism independent of SpriteKit.
struct RainStreakSpawn: Sendable, Equatable {
    let layer: RainLayer
    let startX: Double
    let speed: Double
    let length: CGFloat
    let width: CGFloat
    let opacity: Double
}

enum RainSpawner {
    static func makeStreak(layer: RainLayer, random: RandomSource, bands: [RainBand], sceneWidth: Double) -> RainStreakSpawn {
        RainStreakSpawn(
            layer: layer,
            startX: RainBandLayout.spawnX(bands: bands, random: random, sceneWidth: sceneWidth),
            speed: random.double(in: layer.speedRange),
            length: random.cgFloat(in: layer.lengthRange),
            width: random.cgFloat(in: layer.widthRange),
            opacity: random.double(in: layer.opacityRange)
        )
    }
}

/// Pure per-frame motion functions, kept free of SpriteKit so they're directly unit testable.
enum RainMotion {
    /// Falling velocity for a given `speed` (points/sec) and the play's fixed lean angle.
    /// `leanSign` is -1 or 1, drawn once per play so every streak shares the same consistent tilt.
    static func velocity(speed: Double, angleDegrees: Double, leanSign: Double) -> CGVector {
        let radians = angleDegrees * .pi / 180
        return CGVector(dx: speed * sin(radians) * leanSign, dy: -speed * cos(radians))
    }

    /// `zRotation` that aligns a streak sprite's long axis (local +y, where the texture's opaque
    /// tip is drawn) with its fall direction, so the tip leads and the transparent tail trails.
    static func rotation(for velocity: CGVector) -> CGFloat {
        CGFloat(atan2(velocity.dy, velocity.dx) - .pi / 2)
    }

    /// Birth-rate multiplier: holds at 1 for `steadyDuration`, then ramps linearly to 0 across
    /// `taperDuration` — this is what makes the rain visibly pass rather than cut off.
    static func birthRateMultiplier(
        elapsed: TimeInterval,
        steadyDuration: TimeInterval = RainParams.steadyDuration,
        taperDuration: TimeInterval = RainParams.taperDuration
    ) -> Double {
        guard elapsed > steadyDuration else { return 1 }
        guard taperDuration > 0 else { return 0 }
        let t = (elapsed - steadyDuration) / taperDuration
        return max(0, 1 - t)
    }

    /// Alpha multiplier for a streak whose center sits at `yFraction` (0 = bottom edge, 1 = top)
    /// of the scene height: full strength above the bottom `bottomFadeFraction` band, smoothstepped
    /// to 0 as it crosses it.
    static func bottomFadeAlpha(yFraction: Double, bottomFadeFraction: Double = RainParams.bottomFadeFraction) -> Double {
        guard yFraction < bottomFadeFraction else { return 1 }
        guard bottomFadeFraction > 0 else { return 1 }
        let t = yFraction / bottomFadeFraction
        return Easing.smoothstep(min(max(t, 0), 1))
    }

    /// Alpha for the full-frame dim overlay: eases in over `fadeInDuration` from the start of the
    /// play, then — once `windDownElapsed` is known — eases out over `fadeOutDuration` measured
    /// from that moment. Computed from absolute elapsed time rather than driven by an `SKAction`
    /// so it's deterministic and keeps working with no real render loop pumping actions (e.g. the
    /// contract test's manual `scene.advance` stepping).
    static func dimAlpha(
        elapsed: TimeInterval,
        windDownElapsed: TimeInterval?,
        baseAlpha: CGFloat = RainParams.dimAlpha,
        fadeInDuration: TimeInterval = RainParams.dimFadeInDuration,
        fadeOutDuration: TimeInterval = RainParams.dimFadeOutDuration
    ) -> CGFloat {
        if let windDownElapsed {
            guard fadeOutDuration > 0 else { return 0 }
            let progress = min(max((elapsed - windDownElapsed) / fadeOutDuration, 0), 1)
            return baseAlpha * CGFloat(1 - progress)
        }
        guard fadeInDuration > 0 else { return baseAlpha }
        let progress = min(max(elapsed / fadeInDuration, 0), 1)
        return baseAlpha * CGFloat(progress)
    }
}
