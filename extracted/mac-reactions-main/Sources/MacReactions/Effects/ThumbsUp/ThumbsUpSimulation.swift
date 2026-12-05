import Foundation
import CoreGraphics

/// Tunable constants for the thumbs-up bubble-pop simulation, kept as pure data so timing and
/// curves are unit-testable without a live SpriteKit scene.
enum ThumbsUpParams {
    static let popDuration: TimeInterval = 0.45
    static let glowDuration: TimeInterval = 0.4
    static let exitDuration: TimeInterval = 0.35
    static let reduceMotionFadeDuration: TimeInterval = 0.35

    static let floatAmplitude: CGFloat = 4
    static let floatFrequency: Double = 0.4

    /// Bubble diameter as a fraction of frame height at intensity 1.0.
    static let baseDiameterFraction: CGFloat = 0.20
    /// 👍 glyph diameter as a fraction of the bubble's own diameter.
    static let glyphDiameterFraction: CGFloat = 0.65
    /// Glow ring's peak diameter as a multiple of the bubble's diameter.
    static let glowDiameterMultiple: CGFloat = 1.8
    /// Persistent emissive bloom behind the glyph, as a multiple of the *bubble's* diameter —
    /// sized against the bubble rather than the glyph so it visibly spills past the glass edge,
    /// matching the reference's light bleeding onto the surrounding scene. Present in both motion
    /// variants — it's the icon's inherent look, not a pop animation.
    static let glyphGlowDiameterMultiple: CGFloat = 1.55
    static let glyphGlowAlpha: Double = 0.8

    static let satelliteCountStandard = 3
    static let satelliteCountReduceMotion = 1
    static let satelliteFadeInDuration: TimeInterval = 0.35
    /// Extra delay, on top of the hold phase already starting, before satellites begin fading
    /// in — reads as "appearing just after the pop", not simultaneously with it.
    static let satelliteAppearDelay: TimeInterval = 0.05
    /// Satellites get per-index slots instead of fully random draws: three independent random
    /// angles/distances/sizes could land on top of each other, and two overlapped rim circles
    /// read as one misshapen blob rather than trailing bubbles. Slot i takes angleSlots[i] ±
    /// jitter, sizeTiers[i] ± jitter, and a distance that grows with i — distinct directions,
    /// distinct sizes, no overlap. Angles are degrees from +x, negative = downward (y-up), so
    /// all three trail into the lower-right like the reference.
    /// Slots hug the -45° diagonal rather than fanning across the quadrant, and stay near-equal
    /// across slots: with growing distance, a steepening angle keeps x nearly constant and the
    /// chain reads as vertical, not diagonal. Near-constant angle + growing distance = a straight
    /// receding bottom-right trail, matching the reference (and Gordon's expectation).
    static let satelliteAngleSlotsDegrees: [Double] = [-42, -46, -50]
    static let satelliteAngleJitterDegrees: Double = 3
    static let satelliteSizeTiers: [CGFloat] = [0.18, 0.14, 0.105]
    static let satelliteSizeJitter: CGFloat = 0.01
    /// Distance from the main bubble's center, as a multiple of its radius. Base grows per slot.
    static let satelliteBaseDistanceFraction: CGFloat = 1.2
    static let satelliteDistanceStepPerSlot: CGFloat = 0.45
    static let satelliteDistanceJitterFraction: CGFloat = 0.04
    /// Outward travel away from the bubble along the satellite's own angle, in bubble-radii per
    /// second — the trailing bubbles visibly escape toward the lower-right over the hold.
    static let satelliteTravelSpeedFractionRange: ClosedRange<CGFloat> = 0.14...0.24
    static let satelliteDriftAmplitude: CGFloat = 4
    static let satelliteDriftFrequencyRange: ClosedRange<Double> = 0.18...0.35

    static let popScaleStart: Double = 0.2
    static let tiltStartDegrees: Double = -8
    static let tiltMidDegrees: Double = 4
    static let tiltEndDegrees: Double = 0
    static let exitScaleEnd: Double = 1.15

    /// Bubble size multiplier from intensity: 1.0 at the neutral intensity of 1.0, ±10% at the
    /// extremes of the 0.25...2.0 range. Only the bubble scales with intensity — this is a single
    /// centered glyph, not a particle field, so there's no count to multiply.
    static func bubbleSizeMultiplier(intensity: Double) -> Double {
        let clamped = min(max(intensity, 0.25), 2.0)
        if clamped >= 1 {
            let t = (clamped - 1) / (2.0 - 1)
            return 1 + 0.1 * t
        } else {
            let t = (1 - clamped) / (1 - 0.25)
            return 1 - 0.1 * t
        }
    }
}

/// The randomized parameters for one satellite bubble, generated once at spawn time via
/// `context.random` so a fixed seed reproduces the same trailing bubbles every play.
struct ThumbsUpSatelliteSpawn: Sendable, Equatable {
    let sizeFraction: CGFloat
    let distanceFraction: CGFloat
    let angleDegrees: Double
    /// Bubble-radii per second of outward travel along `angleDegrees`.
    let travelSpeedFraction: CGFloat
    let driftFrequencyX: Double
    let driftFrequencyY: Double
    let driftPhase: Double
}

enum ThumbsUpSatelliteSpawner {
    /// `index` selects the satellite's slot (angle/size/distance tier); see the slot rationale
    /// on `ThumbsUpParams`. Indexes past the slot count reuse the last slot.
    static func makeSatellite(index: Int, random: RandomSource) -> ThumbsUpSatelliteSpawn {
        let slot = min(index, ThumbsUpParams.satelliteAngleSlotsDegrees.count - 1)
        let jitteredAngle = ThumbsUpParams.satelliteAngleSlotsDegrees[slot]
            + random.double(in: -ThumbsUpParams.satelliteAngleJitterDegrees...ThumbsUpParams.satelliteAngleJitterDegrees)
        let jitteredSize = ThumbsUpParams.satelliteSizeTiers[slot]
            + random.cgFloat(in: -ThumbsUpParams.satelliteSizeJitter...ThumbsUpParams.satelliteSizeJitter)
        let distance = ThumbsUpParams.satelliteBaseDistanceFraction
            + ThumbsUpParams.satelliteDistanceStepPerSlot * CGFloat(slot)
            + random.cgFloat(in: -ThumbsUpParams.satelliteDistanceJitterFraction...ThumbsUpParams.satelliteDistanceJitterFraction)
        return ThumbsUpSatelliteSpawn(
            sizeFraction: jitteredSize,
            distanceFraction: distance,
            angleDegrees: jitteredAngle,
            travelSpeedFraction: random.cgFloat(in: ThumbsUpParams.satelliteTravelSpeedFractionRange),
            driftFrequencyX: random.double(in: ThumbsUpParams.satelliteDriftFrequencyRange),
            driftFrequencyY: random.double(in: ThumbsUpParams.satelliteDriftFrequencyRange),
            driftPhase: random.double(in: 0...(2 * .pi))
        )
    }
}

/// Pure per-frame motion/curve functions, each `progress` in `0...1` (clamped) so they're unit
/// testable at known instants without stepping a scene.
enum ThumbsUpMotion {
    /// Pop-in scale: 0.2 -> ~1.1 overshoot -> 1.0, riding `Easing.springOvershoot`.
    static func popScale(progress: Double) -> Double {
        let t = min(max(progress, 0), 1)
        return ThumbsUpParams.popScaleStart + (1 - ThumbsUpParams.popScaleStart) * Easing.springOvershoot(t)
    }

    /// Tilt wiggle in degrees during pop-in: -8° -> +4° -> 0°, eased across two segments so the
    /// direction change at the midpoint doesn't read as a corner.
    static func popTiltDegrees(progress: Double) -> Double {
        let t = min(max(progress, 0), 1)
        if t < 0.5 {
            let local = t / 0.5
            return ThumbsUpParams.tiltStartDegrees
                + (ThumbsUpParams.tiltMidDegrees - ThumbsUpParams.tiltStartDegrees) * Easing.easeInOutCubic(local)
        } else {
            let local = (t - 0.5) / 0.5
            return ThumbsUpParams.tiltMidDegrees
                + (ThumbsUpParams.tiltEndDegrees - ThumbsUpParams.tiltMidDegrees) * Easing.easeInOutCubic(local)
        }
    }

    /// Glow ring diameter, as a multiplier of the bubble's own diameter, as it expands outward.
    static func glowScale(progress: Double) -> CGFloat {
        let t = min(max(progress, 0), 1)
        return 1 + CGFloat(t) * (ThumbsUpParams.glowDiameterMultiple - 1)
    }

    /// Glow ring alpha: starts opaque, eases out to fully transparent.
    static func glowAlpha(progress: Double) -> Double {
        let t = min(max(progress, 0), 1)
        return 1 - Easing.easeInCubic(t)
    }

    /// Gentle vertical bob applied during the hold phase, `elapsed` measured from hold's start.
    static func idleFloatOffset(
        elapsed: TimeInterval,
        amplitude: CGFloat = ThumbsUpParams.floatAmplitude,
        frequency: Double = ThumbsUpParams.floatFrequency
    ) -> CGFloat {
        amplitude * CGFloat(sin(2 * .pi * frequency * elapsed))
    }

    /// Exit scale: 1.0 -> `exitScaleEnd`, easing out.
    static func exitScale(progress: Double) -> Double {
        let t = min(max(progress, 0), 1)
        return 1 + (ThumbsUpParams.exitScaleEnd - 1) * Easing.easeOutCubic(t)
    }

    /// Exit alpha: 1 -> 0, accelerating fade to match the scale-up feeling like it's receding.
    static func exitAlpha(progress: Double) -> Double {
        let t = min(max(progress, 0), 1)
        return 1 - Easing.easeInCubic(t)
    }

    /// Reduce-motion crossfade, shared by the in and out edges: no scale, tilt, or float, just a
    /// smoothed alpha ramp.
    static func crossfadeAlpha(progress: Double) -> Double {
        Easing.smoothstep(min(max(progress, 0), 1))
    }

    /// A satellite bubble's fixed position relative to the main bubble's center, before drift —
    /// derived once from its spawn angle/distance.
    static func satelliteBasePosition(spawn: ThumbsUpSatelliteSpawn, bubbleRadius: CGFloat) -> CGPoint {
        let radians = spawn.angleDegrees * .pi / 180
        let distance = bubbleRadius * spawn.distanceFraction
        return CGPoint(x: distance * CGFloat(cos(radians)), y: distance * CGFloat(sin(radians)))
    }

    /// Satellite fade-in, `elapsed` measured from when that satellite starts appearing (already
    /// delay-adjusted by the caller).
    static func satelliteFadeInAlpha(elapsed: TimeInterval, duration: TimeInterval = ThumbsUpParams.satelliteFadeInDuration) -> Double {
        guard duration > 0 else { return 1 }
        return Easing.smoothstep(min(max(elapsed / duration, 0), 1))
    }

    /// Gentle independent drift added on top of a satellite's base position — different x/y
    /// frequencies so it wanders rather than tracing a perfect circle.
    static func satelliteDriftOffset(
        elapsed: TimeInterval,
        spawn: ThumbsUpSatelliteSpawn,
        amplitude: CGFloat = ThumbsUpParams.satelliteDriftAmplitude
    ) -> CGPoint {
        CGPoint(
            x: amplitude * CGFloat(sin(2 * .pi * spawn.driftFrequencyX * elapsed + spawn.driftPhase)),
            y: amplitude * CGFloat(cos(2 * .pi * spawn.driftFrequencyY * elapsed + spawn.driftPhase))
        )
    }

    /// Straight-line escape along the satellite's own angle — into the lower-right, away from
    /// the bubble — accumulating over the hold so the trail visibly departs.
    static func satelliteTravelOffset(
        elapsed: TimeInterval,
        spawn: ThumbsUpSatelliteSpawn,
        bubbleRadius: CGFloat
    ) -> CGPoint {
        let radians = spawn.angleDegrees * .pi / 180
        let distance = bubbleRadius * spawn.travelSpeedFraction * CGFloat(max(elapsed, 0))
        return CGPoint(x: distance * CGFloat(cos(radians)), y: distance * CGFloat(sin(radians)))
    }
}
