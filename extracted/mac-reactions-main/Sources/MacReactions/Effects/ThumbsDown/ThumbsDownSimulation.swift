import Foundation
import CoreGraphics

/// Tunable constants for the thumbs-down bubble, kept as pure data so they're unit-testable
/// without a live SpriteKit scene.
enum ThumbsDownParams {
    static let popInDuration: TimeInterval = 0.45
    static let popInStartScale: Double = 0.2

    /// Decaying tilt wiggle riding on top of the pop-in, radians.
    static let tiltWiggleAmplitude: Double = 0.12
    static let tiltWiggleFrequency: Double = 2.5

    /// Downward drift, points/sec, once the pop-in settles. ~15pt over the ~2.55s hold that a
    /// default 3s run leaves after pop-in — this is what makes thumbs-down sink where thumbs-up
    /// floats.
    static let sinkRate: CGFloat = 5.9

    /// The glow ring is a quick pulse tied to the pop-in, not a sustained halo.
    static let glowPeakAlpha: Double = 0.55
    static let glowFadeDuration: TimeInterval = 0.35

    static let exitDuration: TimeInterval = 0.6
    /// Exit deflates rather than celebrates: it shrinks slightly instead of growing.
    static let exitScaleTo: Double = 0.9

    static let reduceMotionFadeInDuration: TimeInterval = 0.5
    static let reduceMotionFadeOutDuration: TimeInterval = 0.6

    /// Bubble diameter as a fraction of scene height, before intensity scaling — mid-way through
    /// the spec's 18–22% range.
    static let bubbleDiameterFraction: CGFloat = 0.20
    static let emojiDiameterFraction: CGFloat = 0.65

    /// Small run-to-run variety so every play doesn't land on the exact same pixel/phase, while
    /// staying deterministic under a fixed seed.
    static let positionJitterFraction: CGFloat = 0.015

    /// The glyph reads as a light source in the reference (blown-out white with bloom), not a
    /// flat silhouette — this ramps a behind-the-glyph additive glow up during pop-in and then
    /// holds it, rather than pulsing and fading like the outer ring.
    static let glyphGlowDiameterFraction: CGFloat = 1.7
    static let glyphGlowPeakAlpha: Double = 0.85
    static let glyphGlowRampDuration: TimeInterval = 0.3

    /// Small trailing "empty" bubbles lower-right of the main one, matching the reference's
    /// soap-bubble cluster. Base offsets are fractions of the main bubble's radius in its own
    /// local (child) coordinate space, so they scale and fade with the parent automatically.
    static let satelliteCount = 3
    /// Offsets sit ON the -45° diagonal (each pair ≈ equal magnitudes) so the three bubbles read
    /// as one receding bottom-right trail — the old third offset (0.40, -1.30) pointed almost
    /// straight down and broke the line. Travel then follows each offset's own direction, so the
    /// whole chain departs along the same diagonal.
    static let satelliteBaseOffsetsX: [CGFloat] = [0.62, 1.02, 1.42]
    static let satelliteBaseOffsetsY: [CGFloat] = [-0.60, -1.02, -1.48]
    /// Descending per-slot size tiers (fraction of the main bubble's diameter). Random sizes let
    /// two neighbours draw near-equal sizes and visually merge on the tight diagonal.
    static let satelliteSizeTiers: [Double] = [0.22, 0.17, 0.13]
    static let satelliteSizeJitter: Double = 0.015
    static let satelliteOffsetJitter: Double = 0.05
    /// Seconds between each satellite's appearance, on top of the main pop-in settling.
    static let satelliteStagger: TimeInterval = 0.12
    static let satelliteAppearJitter: ClosedRange<Double> = 0...0.08
    static let satelliteAppearDuration: TimeInterval = 0.3
    /// Bubble-radii per second of outward escape toward the lower-right, matching ThumbsUp.
    static let satelliteTravelSpeedFractionRange: ClosedRange<CGFloat> = 0.14...0.24

    /// Maps intensity (0.25...2.0) to a ±10% size multiplier around 1.0 at intensity 1.0.
    static func intensityScale(_ intensity: Double) -> Double {
        let delta = (intensity - 1.0) * 0.10
        return 1.0 + min(max(delta, -0.10), 0.10)
    }

    static func bubbleDiameter(sceneHeight: CGFloat, intensity: Double) -> CGFloat {
        sceneHeight * bubbleDiameterFraction * CGFloat(intensityScale(intensity))
    }
}

/// Pure per-frame motion functions for the thumbs-down bubble — all `elapsed: TimeInterval ->
/// Double`/`CGFloat` so they're unit testable at known instants without stepping a scene.
enum ThumbsDownMotion {
    /// Pop-in scale: `startScale` through a spring overshoot to 1.0 over `duration`. `elapsed`
    /// beyond `duration` clamps to the settled value, so callers can pass unbounded elapsed
    /// safely once the pop-in is behind them.
    static func popInScale(elapsed: TimeInterval, duration: TimeInterval, startScale: Double) -> Double {
        guard duration > 0 else { return 1 }
        let t = min(max(elapsed / duration, 0), 1)
        let eased = Easing.springOvershoot(t)
        return startScale + (1 - startScale) * eased
    }

    /// Decaying tilt wiggle (radians), active only during the pop-in window; zero before and
    /// after so it never fights the exit animation.
    static func tiltWiggle(elapsed: TimeInterval, duration: TimeInterval, amplitude: Double, frequency: Double, phase: Double = 0) -> Double {
        guard duration > 0, elapsed >= 0, elapsed <= duration else { return 0 }
        let t = elapsed / duration
        let decay = 1 - t
        return amplitude * decay * sin(2 * .pi * frequency * elapsed + phase)
    }

    /// Downward drift (points, negative = down) that begins once the pop-in settles and grows at
    /// a constant rate through the hold and into the exit — thumbs-down keeps sinking rather than
    /// floating, all the way to removal.
    static func sinkOffset(elapsed: TimeInterval, popInDuration: TimeInterval, rate: CGFloat) -> CGFloat {
        guard elapsed > popInDuration else { return 0 }
        return -rate * CGFloat(elapsed - popInDuration)
    }

    /// Glow ring alpha: rises with the pop-in, then eases back to zero shortly after — a quick
    /// pulse rather than a held halo.
    static func glowAlpha(elapsed: TimeInterval, popInDuration: TimeInterval, peak: Double, fadeDuration: TimeInterval) -> Double {
        if elapsed <= popInDuration {
            guard popInDuration > 0 else { return peak }
            return peak * Easing.easeOutCubic(min(max(elapsed / popInDuration, 0), 1))
        }
        guard fadeDuration > 0 else { return 0 }
        let t = min(max((elapsed - popInDuration) / fadeDuration, 0), 1)
        return peak * (1 - Easing.easeInCubic(t))
    }

    /// 0...1 progress through the exit, given time since `windDown()` and the exit's duration.
    static func exitProgress(exitElapsed: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0 else { return 1 }
        return min(max(exitElapsed / duration, 0), 1)
    }

    /// Scale multiplier applied on top of the settled pop-in scale during exit — deflates toward
    /// `toScale` instead of growing.
    static func exitScale(progress: Double, toScale: Double) -> Double {
        1 - (1 - toScale) * Easing.smoothstep(progress)
    }

    static func exitAlpha(progress: Double) -> Double {
        1 - Easing.smoothstep(progress)
    }

    /// Reduce-motion crossfade in — no spring, no sink, just an ease.
    static func fadeInAlpha(elapsed: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0 else { return 1 }
        return Easing.easeOutCubic(min(max(elapsed / duration, 0), 1))
    }

    /// Reduce-motion crossfade out.
    static func fadeOutAlpha(exitElapsed: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0 else { return 0 }
        return 1 - Easing.easeInCubic(min(max(exitElapsed / duration, 0), 1))
    }

    /// Glyph bloom: ramps up during pop-in and then holds at `peak` — unlike the outer ring's
    /// pulse, the glyph reads as a constant light source, so it doesn't decay on its own. It only
    /// fades because it's parented to the bubble and inherits the bubble's exit alpha.
    static func glyphGlowAlpha(elapsed: TimeInterval, rampDuration: TimeInterval, peak: Double) -> Double {
        guard rampDuration > 0 else { return peak }
        let t = min(max(elapsed / rampDuration, 0), 1)
        return peak * Easing.easeOutCubic(t)
    }

    /// Shared 0...1 entrance progress for a satellite bubble: silent until `appearAt`, then eases
    /// in over `duration`. Used for both its scale and alpha so it grows and fades in together.
    static func satelliteAppear(elapsed: TimeInterval, appearAt: TimeInterval, duration: TimeInterval) -> Double {
        guard elapsed > appearAt, duration > 0 else { return elapsed > appearAt ? 1 : 0 }
        let t = min(max((elapsed - appearAt) / duration, 0), 1)
        return Easing.easeOutCubic(t)
    }
}

/// A trailing "empty" bubble's randomized parameters, generated once at `begin()`. Offsets are
/// fractions of the main bubble's radius in its local coordinate space.
struct ThumbsDownSatelliteSpawn: Sendable, Equatable {
    let offsetXFraction: CGFloat
    let offsetYFraction: CGFloat
    let sizeFraction: Double
    let appearAt: TimeInterval
    /// Bubble-radii per second of outward travel along the satellite's own offset direction —
    /// the trail visibly escapes toward the lower-right instead of hovering in place.
    let travelSpeedFraction: CGFloat
}

enum ThumbsDownSatelliteSpawner {
    /// Draws `ThumbsDownParams.satelliteCount` satellites from `random`, staggered after the main
    /// pop-in settles.
    static func makeSatellites(random: RandomSource) -> [ThumbsDownSatelliteSpawn] {
        (0..<ThumbsDownParams.satelliteCount).map { index in
            let baseX = ThumbsDownParams.satelliteBaseOffsetsX[index]
            let baseY = ThumbsDownParams.satelliteBaseOffsetsY[index]
            let jitter = ThumbsDownParams.satelliteOffsetJitter
            let sizeJitter = ThumbsDownParams.satelliteSizeJitter
            return ThumbsDownSatelliteSpawn(
                offsetXFraction: baseX + random.cgFloat(in: -jitter...jitter),
                offsetYFraction: baseY + random.cgFloat(in: -jitter...jitter),
                sizeFraction: ThumbsDownParams.satelliteSizeTiers[index] + random.double(in: -sizeJitter...sizeJitter),
                appearAt: ThumbsDownParams.popInDuration
                    + Double(index) * ThumbsDownParams.satelliteStagger
                    + random.double(in: ThumbsDownParams.satelliteAppearJitter),
                travelSpeedFraction: random.cgFloat(in: ThumbsDownParams.satelliteTravelSpeedFractionRange)
            )
        }
    }
}

extension ThumbsDownMotion {
    /// Straight-line escape along the satellite's own offset direction, accumulating from the
    /// moment it appears. Returned in bubble-radius fractions; the caller multiplies by radius.
    static func satelliteTravelFractions(
        elapsed: TimeInterval,
        spawn: ThumbsDownSatelliteSpawn
    ) -> CGPoint {
        let travelTime = CGFloat(max(elapsed - spawn.appearAt, 0))
        let length = sqrt(spawn.offsetXFraction * spawn.offsetXFraction + spawn.offsetYFraction * spawn.offsetYFraction)
        guard length > 0 else { return .zero }
        let distance = spawn.travelSpeedFraction * travelTime
        return CGPoint(
            x: spawn.offsetXFraction / length * distance,
            y: spawn.offsetYFraction / length * distance
        )
    }
}
