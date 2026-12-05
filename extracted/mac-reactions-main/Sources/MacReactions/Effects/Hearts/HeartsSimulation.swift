import Foundation
import CoreGraphics

/// Tunable constants for the hearts simulation, kept as pure data so they're unit-testable
/// without a live SpriteKit scene.
enum HeartsParams {
    /// Hearts spawned across a full standard-motion run at intensity 1.0 — tuned together with
    /// `staggerInterval` and `riseSpeedFractionRange` so ~9-10 are concurrently visible at peak,
    /// matching the reference's density (an earlier pass at count 8 / stagger 0.4 peaked around 6).
    static let baseHeartCount = 10
    static let staggerInterval: TimeInterval = 0.32

    /// The reference hearts span roughly 8-16% of frame height; 40-90pt read noticeably smaller.
    static let sizeRange: ClosedRange<CGFloat> = 70...130

    static let popInDuration: TimeInterval = 0.3
    static let popInStartScale: Double = 0.3

    /// Rise speed as a fraction of frame height per second (not a literal pt/s): 60-110 pt/s only
    /// reads right on a small overlay tile, and stalls badly on the demo's 1280x720 canvas — a
    /// heart spawned low at the slow end would take 9+ seconds to clear frame, well past the
    /// reference clip's ~5.5s full run. Scaling by frame height keeps total lifetime bounded (and
    /// the reference's timing envelope intact) regardless of the scene's actual size.
    static let riseSpeedFractionRange: ClosedRange<Double> = 0.24...0.36
    static let wobbleAmplitude: CGFloat = 20
    static let wobbleFrequencyRange: ClosedRange<Double> = 0.4...0.6
    /// Tilt tracks the horizontal wobble, so a heart leans into the direction it's drifting.
    static let tiltAmplitude: Double = .pi / 14

    /// Total scale growth (fraction) accrued across a heart's full rise, spawn to despawn.
    static let growthFactor: Double = 0.15

    /// Fraction of frame height at which a heart starts fading, and the fraction at which it's
    /// fully gone (past the top edge, not right at it, so hearts don't hard-cut mid-frame).
    static let fadeStartHeightFraction: Double = 0.75
    static let fadeEndHeightFraction: Double = 1.05

    static let spawnXFractionRange: ClosedRange<Double> = 0.15...0.85
    static let spawnYFractionRange: ClosedRange<Double> = 0.0...0.33

    static let reduceMotionHeartCount = 3
    static let reduceMotionStagger: TimeInterval = 0.25
    static let reduceMotionFadeInDuration: TimeInterval = 0.6
    static let reduceMotionHoldDuration: TimeInterval = 2.3
    static let reduceMotionFadeOutDuration: TimeInterval = 1.0
    static let reduceMotionXFractionRange: ClosedRange<Double> = 0.2...0.8
    static let reduceMotionYFractionRange: ClosedRange<Double> = 0.3...0.7

    /// Total lifetime of one reduce-motion fade-in/hold/fade-out cycle.
    static var reduceMotionCycleDuration: TimeInterval {
        reduceMotionFadeInDuration + reduceMotionHoldDuration + reduceMotionFadeOutDuration
    }

    static func heartCount(intensity: Double) -> Int {
        max(1, Int((Double(baseHeartCount) * intensity).rounded()))
    }
}

/// The randomized parameters for a single heart, generated once at spawn time. Kept as a value
/// type so the generator (`HeartsSpawner`) is trivially testable for determinism.
struct HeartSpawn: Sendable, Equatable {
    let size: CGFloat
    let xFraction: Double
    let yFraction: Double
    /// Frame-heights per second; the effect converts this to a literal pt/s using the scene's
    /// actual size (see `HeartsParams.riseSpeedFractionRange`).
    let riseSpeedFraction: Double
    let wobbleFrequency: Double
    let wobblePhase: Double
    let spawnDelay: TimeInterval
}

enum HeartsSpawner {
    /// Draws one heart's parameters from `random`. `index` positions it in the staggered spawn
    /// order; the actual stagger jitter still comes from `random` so seeds stay deterministic.
    static func makeHeart(index: Int, random: RandomSource) -> HeartSpawn {
        HeartSpawn(
            size: random.cgFloat(in: HeartsParams.sizeRange),
            xFraction: random.double(in: HeartsParams.spawnXFractionRange),
            yFraction: random.double(in: HeartsParams.spawnYFractionRange),
            riseSpeedFraction: random.double(in: HeartsParams.riseSpeedFractionRange),
            wobbleFrequency: random.double(in: HeartsParams.wobbleFrequencyRange),
            wobblePhase: random.double(in: 0...(2 * .pi)),
            spawnDelay: TimeInterval(index) * HeartsParams.staggerInterval + random.double(in: -0.05...0.05)
        )
    }

    /// Draws one reduce-motion heart's parameters: fixed in place, no rise/wobble fields needed.
    static func makeReduceMotionHeart(index: Int, random: RandomSource) -> ReduceMotionHeartSpawn {
        ReduceMotionHeartSpawn(
            size: random.cgFloat(in: HeartsParams.sizeRange),
            xFraction: random.double(in: HeartsParams.reduceMotionXFractionRange),
            yFraction: random.double(in: HeartsParams.reduceMotionYFractionRange),
            spawnDelay: TimeInterval(index) * HeartsParams.reduceMotionStagger
        )
    }
}

/// The randomized parameters for a single reduce-motion heart — no motion fields, since it fades
/// in place rather than rising.
struct ReduceMotionHeartSpawn: Sendable, Equatable {
    let size: CGFloat
    let xFraction: Double
    let yFraction: Double
    let spawnDelay: TimeInterval
}

/// Pure per-frame motion functions — all keyed on `ageSinceSpawn`/height fraction so they can be
/// unit tested at known instants without stepping a scene.
enum HeartsMotion {
    /// Vertical position in points, given the heart's spawn height and constant rise speed.
    static func positionY(spawnY: CGFloat, riseSpeed: Double, ageSinceSpawn: TimeInterval) -> CGFloat {
        spawnY + CGFloat(riseSpeed * max(ageSinceSpawn, 0))
    }

    /// Horizontal wobble offset in points, sine-driven with a per-heart phase.
    static func wobbleOffset(ageSinceSpawn: TimeInterval, frequency: Double, phase: Double, amplitude: CGFloat = HeartsParams.wobbleAmplitude) -> CGFloat {
        amplitude * CGFloat(sin(2 * .pi * frequency * ageSinceSpawn + phase))
    }

    /// Slight tilt in radians that tracks the wobble, so the heart leans into its drift.
    static func tilt(ageSinceSpawn: TimeInterval, frequency: Double, phase: Double, amplitude: Double = HeartsParams.tiltAmplitude) -> CGFloat {
        CGFloat(amplitude * cos(2 * .pi * frequency * ageSinceSpawn + phase))
    }

    /// Pop-in scale: eases from `startScale` to 1.0 with a slight spring overshoot over
    /// `popInDuration`, then holds at 1.0 until `growthScale` takes over.
    static func popScale(ageSinceSpawn: TimeInterval, popInDuration: TimeInterval = HeartsParams.popInDuration, startScale: Double = HeartsParams.popInStartScale) -> Double {
        guard popInDuration > 0 else { return 1 }
        let progress = min(max(ageSinceSpawn / popInDuration, 0), 1)
        let eased = Easing.springOvershoot(progress)
        return startScale + (1 - startScale) * eased
    }

    /// Gradual growth over the rise, `heightProgress` being 0...1 from spawn to despawn height.
    static func growthScale(heightProgress: Double, growthFactor: Double = HeartsParams.growthFactor) -> Double {
        1 + growthFactor * min(max(heightProgress, 0), 1)
    }

    /// Combined pop-in + growth scale for a given instant.
    static func scale(ageSinceSpawn: TimeInterval, heightProgress: Double) -> Double {
        popScale(ageSinceSpawn: ageSinceSpawn) * growthScale(heightProgress: heightProgress)
    }

    /// 0...1 progress of a heart's rise from its spawn height to its despawn height, in frame-height
    /// fractions (so it's independent of the per-heart rise speed and the scene's actual size).
    static func heightProgress(spawnYFraction: Double, currentYFraction: Double, despawnYFraction: Double = HeartsParams.fadeEndHeightFraction) -> Double {
        guard despawnYFraction > spawnYFraction else { return 1 }
        return min(max((currentYFraction - spawnYFraction) / (despawnYFraction - spawnYFraction), 0), 1)
    }

    /// Alpha for a heart at a given height fraction of the frame — opaque until
    /// `fadeStartHeightFraction`, then smoothsteps to 0 by `fadeEndHeightFraction`.
    static func fadeAlpha(
        heightFraction: Double,
        fadeStart: Double = HeartsParams.fadeStartHeightFraction,
        fadeEnd: Double = HeartsParams.fadeEndHeightFraction
    ) -> Double {
        guard heightFraction > fadeStart else { return 1 }
        guard fadeEnd > fadeStart else { return 0 }
        let t = (heightFraction - fadeStart) / (fadeEnd - fadeStart)
        return 1 - Easing.smoothstep(min(max(t, 0), 1))
    }

    /// Reduce-motion alpha: a single fade-in / hold / fade-out cycle in place, no travel.
    static func reduceMotionAlpha(
        ageSinceSpawn: TimeInterval,
        fadeIn: TimeInterval = HeartsParams.reduceMotionFadeInDuration,
        hold: TimeInterval = HeartsParams.reduceMotionHoldDuration,
        fadeOut: TimeInterval = HeartsParams.reduceMotionFadeOutDuration
    ) -> Double {
        guard ageSinceSpawn >= 0 else { return 0 }
        if ageSinceSpawn < fadeIn {
            return Easing.smoothstep(ageSinceSpawn / max(fadeIn, 0.0001))
        }
        let afterHold = ageSinceSpawn - fadeIn
        if afterHold < hold {
            return 1
        }
        let fadeProgress = (afterHold - hold) / max(fadeOut, 0.0001)
        return 1 - Easing.smoothstep(min(max(fadeProgress, 0), 1))
    }
}
