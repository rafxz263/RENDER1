import Foundation
import CoreGraphics

/// Tunable constants for the lasers simulation, kept as pure data so they're unit-testable
/// without a live SpriteKit scene.
enum LasersParams {
    static let fadeInDuration: TimeInterval = 0.5
    static let fadeOutDuration: TimeInterval = 0.5

    /// Beams/clouds at intensity 1.0; the "baseline ~5 beams" the effect is specced against.
    static let baseBeamCount = 5
    /// ~1.8x the original count so the lower two-thirds reads as consistently fogged across the
    /// full width — 5 clouds left visible gaps to one side too often depending on the seed.
    static let baseFogCloudCount = 9
    static let reduceMotionFogCloudCount = 2

    static func beamCount(intensity: Double) -> Int {
        max(2, Int((Double(baseBeamCount) * intensity).rounded()))
    }

    static func fogCloudCount(intensity: Double) -> Int {
        max(2, Int((Double(baseFogCloudCount) * intensity).rounded()))
    }

    /// The inner hot disc — small and near-pure-white (see `coreColorBlendFactor`).
    static let coreHotDiameterFraction: CGFloat = 0.36
    /// The outer bloom layer — larger and fully hue-tinted, so the composite reads as a
    /// white-hot center fading into a colored glow rather than one uniformly-tinted disc. Kept
    /// well short of flooding the whole frame — the reference's halo is a contained bloom around
    /// the core, not a room-filling wash (that's the ambient tint's job).
    static let haloDiameterFraction: CGFloat = 0.5
    static let haloPeakAlpha: Double = 0.45
    static let corePulseAmplitude: CGFloat = 0.06
    static let corePulseFrequency: Double = 0.6
    /// How strongly the core sprite takes on the current hue; kept very low so the plateau at
    /// its center reads as genuinely overexposed white, matching the reference. The halo layer
    /// (full-strength tint) is what carries the hue around it.
    static let coreColorBlendFactor: CGFloat = 0.12

    static let fogDiameterFraction: ClosedRange<CGFloat> = 0.22...0.7
    /// Vertical placement (0 = bottom, per the engine's bottom-left origin) is biased into the
    /// lower two-thirds of frame, matching the reference recording's fog concentration.
    static let fogYFractionRange: ClosedRange<Double> = 0...0.62
    static let fogDriftRadiusFraction: ClosedRange<CGFloat> = 0.04...0.12
    static let fogDriftSpeedRange: ClosedRange<Double> = 0.05...0.12
    static let fogAlphaRange: ClosedRange<Double> = 0.32...0.52
    /// Number of distinct lumpy cloud-texture layouts; clouds pick one another randomly so a
    /// run's fog doesn't read as the same silhouette repeated.
    static let fogTextureVariantCount = 3

    static let beamLengthMultiplierRange: ClosedRange<CGFloat> = 0.55...1.0
    static let beamWidthFractionRange: ClosedRange<CGFloat> = 0.16...0.26
    static let beamSweepSpeedRange: ClosedRange<Double> = 0.03...0.09
    static let beamFlickerFrequencyRange: ClosedRange<Double> = 0.15...0.35
    /// Kept low — the reference shows beams as soft radiance glimpsed through fog, never a
    /// distinct visible shaft. A thin beam reads as a laser line no matter how faint; the width
    /// range above keeps them broad so a lower alpha still looks like light, not a line.
    static let beamAlphaRange: ClosedRange<Double> = 0.03...0.07

    /// Alpha of the full-frame hue wash (spec point (d): "the whole composition tints the
    /// frame"). Subtle by design — a cast, not a color filter.
    static let ambientTintAlpha: Double = 0.09
}

/// The purple → pink/red → yellow → green → cyan hue cycle that's the effect's signature.
/// Values are fractions of the hue wheel (0...1), dropping straight into
/// `NSColor(hue:saturation:brightness:alpha:)`.
enum LaserHue {
    static let keyframes: [Double] = [280.0 / 360, 336.0 / 360, 50.0 / 360, 130.0 / 360, 190.0 / 360]
    static let stepDuration: TimeInterval = 1.0
    static var period: TimeInterval { stepDuration * Double(keyframes.count) }

    /// Continuous hue at `elapsed` seconds, looping through `keyframes` forever with a
    /// smoothstepped ease between each pair so the cycle never has a visible "snap".
    static func hue(at elapsed: TimeInterval) -> Double {
        let wrapped = elapsed.truncatingRemainder(dividingBy: period)
        let normalized = wrapped < 0 ? wrapped + period : wrapped
        let index = min(Int(normalized / stepDuration), keyframes.count - 1)
        let nextIndex = (index + 1) % keyframes.count
        let localT = (normalized - Double(index) * stepDuration) / stepDuration
        let eased = Easing.smoothstep(localT)
        return lerpHue(from: keyframes[index], to: keyframes[nextIndex], t: eased)
    }

    /// Shortest-path circular interpolation so the cycle always advances the direction observed
    /// in the reference (never backtracks around the wheel).
    private static func lerpHue(from: Double, to: Double, t: Double) -> Double {
        var delta = to - from
        if delta > 0.5 { delta -= 1 }
        if delta < -0.5 { delta += 1 }
        let result = (from + delta * t).truncatingRemainder(dividingBy: 1)
        return result < 0 ? result + 1 : result
    }
}

/// Fade-in/fade-out alpha envelope wrapping the effect's spawn window and wind-down tail. All
/// three visual elements (core, fog, beams) multiply their own alpha by this so the whole
/// composition breathes in and out together.
enum LasersEnvelope {
    static func alpha(elapsed: TimeInterval, windDownElapsed: TimeInterval?) -> Double {
        let fadeIn = Easing.smoothstep(elapsed / LasersParams.fadeInDuration)
        guard let windDownElapsed else { return fadeIn }
        let sinceWindDown = elapsed - windDownElapsed
        guard sinceWindDown > 0 else { return fadeIn }
        let fadeOut = 1 - Easing.smoothstep(sinceWindDown / LasersParams.fadeOutDuration)
        return min(fadeIn, fadeOut)
    }

    static func isComplete(elapsed: TimeInterval, windDownElapsed: TimeInterval) -> Bool {
        elapsed - windDownElapsed >= LasersParams.fadeOutDuration
    }
}

/// The randomized parameters for a single fog cloud, generated once at `begin()`. Clouds persist
/// for the whole play and drift rather than spawn/despawn — the reference shows a fixed volumetric
/// mass that breathes, not a particle stream.
struct LaserFogSpawn: Sendable, Equatable {
    let xFraction: Double
    let yFraction: Double
    let diameterFraction: CGFloat
    let driftRadiusFraction: CGFloat
    let driftSpeed: Double
    let driftPhase: Double
    let alpha: Double
    /// Which of the lumpy cloud-texture layouts (`0..<LasersParams.fogTextureVariantCount`) this
    /// cloud renders with.
    let textureVariant: Int
}

enum LaserFogSpawner {
    static func makeCloud(random: RandomSource) -> LaserFogSpawn {
        LaserFogSpawn(
            xFraction: random.double(in: 0...1),
            yFraction: random.double(in: LasersParams.fogYFractionRange),
            diameterFraction: random.cgFloat(in: LasersParams.fogDiameterFraction),
            driftRadiusFraction: random.cgFloat(in: LasersParams.fogDriftRadiusFraction),
            driftSpeed: random.double(in: LasersParams.fogDriftSpeedRange) * (random.bool() ? 1 : -1),
            driftPhase: random.double(in: 0...(2 * .pi)),
            alpha: random.double(in: LasersParams.fogAlphaRange),
            textureVariant: random.int(in: 0...(LasersParams.fogTextureVariantCount - 1))
        )
    }
}

/// Pure per-frame drift for a fog cloud — a slow circular wander around its base position, so
/// the volumetric fog reads as alive without ever moving fast enough to look like weather.
enum LaserFogMotion {
    static func offset(elapsed: TimeInterval, spawn: LaserFogSpawn, size: CGSize) -> CGPoint {
        let radius = spawn.driftRadiusFraction * min(size.width, size.height)
        let angle = 2 * .pi * spawn.driftSpeed * elapsed + spawn.driftPhase
        return CGPoint(x: radius * CGFloat(cos(angle)), y: radius * CGFloat(sin(angle)) * 0.5)
    }
}

/// The randomized parameters for a single beam, generated once at `begin()`. Like fog clouds,
/// beams persist for the whole play — they sweep and flicker in place rather than spawning anew.
struct LaserBeamSpawn: Sendable, Equatable {
    let baseAngle: Double
    let sweepSpeed: Double
    let lengthMultiplier: CGFloat
    let widthFraction: CGFloat
    let flickerFrequency: Double
    let flickerPhase: Double
    let alpha: Double
}

enum LaserBeamSpawner {
    static func makeBeam(random: RandomSource) -> LaserBeamSpawn {
        LaserBeamSpawn(
            baseAngle: random.double(in: 0...(2 * .pi)),
            sweepSpeed: random.double(in: LasersParams.beamSweepSpeedRange) * (random.bool() ? 1 : -1),
            lengthMultiplier: random.cgFloat(in: LasersParams.beamLengthMultiplierRange),
            widthFraction: random.cgFloat(in: LasersParams.beamWidthFractionRange),
            flickerFrequency: random.double(in: LasersParams.beamFlickerFrequencyRange),
            flickerPhase: random.double(in: 0...(2 * .pi)),
            alpha: random.double(in: LasersParams.beamAlphaRange)
        )
    }
}

enum LaserBeamMotion {
    static func angle(elapsed: TimeInterval, spawn: LaserBeamSpawn) -> CGFloat {
        CGFloat(spawn.baseAngle + spawn.sweepSpeed * elapsed)
    }

    /// Intermittent visibility (0...1) so beams read as flickering through fog rather than solid,
    /// unwavering shafts — floors the sine wave's lower half at zero instead of just dimming it,
    /// which gives real gaps rather than a shimmer.
    static func flicker(elapsed: TimeInterval, spawn: LaserBeamSpawn) -> Double {
        max(0, sin(2 * .pi * spawn.flickerFrequency * elapsed + spawn.flickerPhase))
    }
}

enum LaserCoreMotion {
    static func pulseScale(elapsed: TimeInterval) -> CGFloat {
        1 + LasersParams.corePulseAmplitude * CGFloat(sin(2 * .pi * LasersParams.corePulseFrequency * elapsed))
    }
}
