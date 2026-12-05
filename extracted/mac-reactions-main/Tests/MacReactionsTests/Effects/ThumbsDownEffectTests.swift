import Testing
import CoreGraphics
@testable import MacReactions

@Suite("ThumbsDownSimulation")
struct ThumbsDownEffectTests {
    @Test("Bubble diameter scales ±10% with intensity, clamped at the extremes")
    func bubbleDiameterScalesWithIntensity() {
        let base = ThumbsDownParams.bubbleDiameter(sceneHeight: 1000, intensity: 1.0)
        #expect(base == 1000 * ThumbsDownParams.bubbleDiameterFraction)

        let boosted = ThumbsDownParams.bubbleDiameter(sceneHeight: 1000, intensity: 2.0)
        #expect(boosted > base)
        #expect(abs(boosted / base - 1.10) < 0.0001)

        let reduced = ThumbsDownParams.bubbleDiameter(sceneHeight: 1000, intensity: 0.25)
        #expect(reduced < base)

        // Clamp: pushing intensity far past its documented range should not blow past ±10%.
        let extreme = ThumbsDownParams.bubbleDiameter(sceneHeight: 1000, intensity: 10.0)
        #expect(abs(extreme / base - 1.10) < 0.0001)
    }

    @Test("Pop-in scale starts small, overshoots past 1, and settles exactly at 1")
    func popInScaleOvershootsThenSettles() {
        let start = ThumbsDownMotion.popInScale(elapsed: 0, duration: 0.45, startScale: 0.2)
        #expect(abs(start - 0.2) < 0.0001)

        let settled = ThumbsDownMotion.popInScale(elapsed: 0.45, duration: 0.45, startScale: 0.2)
        #expect(abs(settled - 1.0) < 0.0001)

        // Somewhere before settling, the spring should overshoot past 1.
        var peak = 0.0
        var t = 0.0
        while t <= 0.45 {
            peak = max(peak, ThumbsDownMotion.popInScale(elapsed: t, duration: 0.45, startScale: 0.2))
            t += 0.01
        }
        #expect(peak > 1.0)

        // Elapsed beyond the pop-in duration stays locked at the settled value.
        let held = ThumbsDownMotion.popInScale(elapsed: 5, duration: 0.45, startScale: 0.2)
        #expect(held == settled)
    }

    @Test("Tilt wiggle is zero at the pop-in boundaries and silent afterward")
    func tiltWiggleDecaysToZero() {
        #expect(ThumbsDownMotion.tiltWiggle(elapsed: 0, duration: 0.45, amplitude: 0.12, frequency: 2.5) == 0)
        #expect(ThumbsDownMotion.tiltWiggle(elapsed: 1.0, duration: 0.45, amplitude: 0.12, frequency: 2.5) == 0)

        var t = 0.0
        while t <= 0.45 {
            let tilt = ThumbsDownMotion.tiltWiggle(elapsed: t, duration: 0.45, amplitude: 0.12, frequency: 2.5)
            #expect(abs(tilt) <= 0.12 + 0.0001)
            t += 0.01
        }
    }

    @Test("Sink offset stays put through pop-in, then grows downward at a constant rate")
    func sinkOffsetGrowsAfterPopIn() {
        #expect(ThumbsDownMotion.sinkOffset(elapsed: 0.2, popInDuration: 0.45, rate: 5.9) == 0)
        #expect(ThumbsDownMotion.sinkOffset(elapsed: 0.45, popInDuration: 0.45, rate: 5.9) == 0)

        let afterOneSecond = ThumbsDownMotion.sinkOffset(elapsed: 1.45, popInDuration: 0.45, rate: 5.9)
        #expect(afterOneSecond < 0)
        #expect(abs(afterOneSecond - (-5.9)) < 0.0001)

        let afterTwoSeconds = ThumbsDownMotion.sinkOffset(elapsed: 2.45, popInDuration: 0.45, rate: 5.9)
        #expect(afterTwoSeconds < afterOneSecond, "sink should keep growing, not plateau")
    }

    @Test("Glow alpha pulses with the pop-in then fades to zero, never exceeding peak")
    func glowAlphaPulsesThenFades() {
        #expect(ThumbsDownMotion.glowAlpha(elapsed: 0, popInDuration: 0.45, peak: 0.55, fadeDuration: 0.35) == 0)

        let atPeak = ThumbsDownMotion.glowAlpha(elapsed: 0.45, popInDuration: 0.45, peak: 0.55, fadeDuration: 0.35)
        #expect(abs(atPeak - 0.55) < 0.0001)

        let afterFade = ThumbsDownMotion.glowAlpha(elapsed: 0.45 + 0.35, popInDuration: 0.45, peak: 0.55, fadeDuration: 0.35)
        #expect(abs(afterFade) < 0.0001)

        var t = 0.0
        while t <= 1.0 {
            #expect(ThumbsDownMotion.glowAlpha(elapsed: t, popInDuration: 0.45, peak: 0.55, fadeDuration: 0.35) <= 0.55 + 0.0001)
            t += 0.02
        }
    }

    @Test("Exit deflates toward the target scale and fades fully out by the end")
    func exitDeflatesAndFades() {
        #expect(ThumbsDownMotion.exitProgress(exitElapsed: 0, duration: 0.6) == 0)
        #expect(ThumbsDownMotion.exitProgress(exitElapsed: 0.6, duration: 0.6) == 1)
        #expect(ThumbsDownMotion.exitProgress(exitElapsed: 10, duration: 0.6) == 1)

        #expect(ThumbsDownMotion.exitScale(progress: 0, toScale: 0.9) == 1)
        #expect(abs(ThumbsDownMotion.exitScale(progress: 1, toScale: 0.9) - 0.9) < 0.0001)

        #expect(ThumbsDownMotion.exitAlpha(progress: 0) == 1)
        #expect(ThumbsDownMotion.exitAlpha(progress: 1) == 0)
    }

    @Test("Reduce-motion crossfades are monotonic and bounded to 0...1")
    func reduceMotionCrossfadesAreMonotonic() {
        #expect(ThumbsDownMotion.fadeInAlpha(elapsed: 0, duration: 0.5) == 0)
        #expect(abs(ThumbsDownMotion.fadeInAlpha(elapsed: 0.5, duration: 0.5) - 1) < 0.0001)

        #expect(abs(ThumbsDownMotion.fadeOutAlpha(exitElapsed: 0, duration: 0.6) - 1) < 0.0001)
        #expect(ThumbsDownMotion.fadeOutAlpha(exitElapsed: 0.6, duration: 0.6) == 0)

        var previous = -1.0
        var t = 0.0
        while t <= 0.5 {
            let value = ThumbsDownMotion.fadeInAlpha(elapsed: t, duration: 0.5)
            #expect(value >= previous - 0.0001)
            #expect(value >= 0 && value <= 1)
            previous = value
            t += 0.05
        }
    }

    @Test("Glyph glow ramps up during pop-in then holds at peak, never exceeding it")
    func glyphGlowRampsThenHolds() {
        #expect(ThumbsDownMotion.glyphGlowAlpha(elapsed: 0, rampDuration: 0.3, peak: 0.85) == 0)

        let atEnd = ThumbsDownMotion.glyphGlowAlpha(elapsed: 0.3, rampDuration: 0.3, peak: 0.85)
        #expect(abs(atEnd - 0.85) < 0.0001)

        // Unlike the outer ring, the glyph glow holds indefinitely once ramped — it only fades
        // because it inherits the parent bubble's exit alpha, not on its own.
        let held = ThumbsDownMotion.glyphGlowAlpha(elapsed: 10, rampDuration: 0.3, peak: 0.85)
        #expect(held == atEnd)

        var t = 0.0
        while t <= 0.3 {
            #expect(ThumbsDownMotion.glyphGlowAlpha(elapsed: t, rampDuration: 0.3, peak: 0.85) <= 0.85 + 0.0001)
            t += 0.02
        }
    }

    @Test("Satellite entrance is silent until its appear time, then eases in and holds at 1")
    func satelliteAppearEasesInThenHolds() {
        #expect(ThumbsDownMotion.satelliteAppear(elapsed: 0.4, appearAt: 0.5, duration: 0.3) == 0)
        #expect(ThumbsDownMotion.satelliteAppear(elapsed: 0.5, appearAt: 0.5, duration: 0.3) == 0)

        let mid = ThumbsDownMotion.satelliteAppear(elapsed: 0.65, appearAt: 0.5, duration: 0.3)
        #expect(mid > 0 && mid < 1)

        let done = ThumbsDownMotion.satelliteAppear(elapsed: 0.8, appearAt: 0.5, duration: 0.3)
        #expect(abs(done - 1) < 0.0001)

        let held = ThumbsDownMotion.satelliteAppear(elapsed: 5, appearAt: 0.5, duration: 0.3)
        #expect(held == 1)
    }

    @Test("Satellite spawns are deterministic under a fixed seed and staggered after pop-in")
    func satelliteSpawnsAreDeterministicAndStaggered() {
        let a = RandomSource(seed: 7)
        let b = RandomSource(seed: 7)
        let spawnsA = ThumbsDownSatelliteSpawner.makeSatellites(random: a)
        let spawnsB = ThumbsDownSatelliteSpawner.makeSatellites(random: b)
        #expect(spawnsA == spawnsB)
        #expect(spawnsA.count == ThumbsDownParams.satelliteCount)

        for (index, spawn) in spawnsA.enumerated() {
            #expect(spawn.appearAt >= ThumbsDownParams.popInDuration)
            let tier = ThumbsDownParams.satelliteSizeTiers[index]
            #expect(abs(spawn.sizeFraction - tier) <= ThumbsDownParams.satelliteSizeJitter + 0.0001)
        }

        // Staggered: later satellites in the base offset list appear no earlier than the first.
        let appearTimes = spawnsA.map(\.appearAt).sorted()
        #expect(appearTimes.first! <= appearTimes.last!)
    }

    @Test("Satellites form one bottom-right diagonal chain: similar angles, growing distance, no overlap")
    func satellitesFormDiagonalChain() {
        for seed in UInt64(1)...30 {
            let spawns = ThumbsDownSatelliteSpawner.makeSatellites(random: RandomSource(seed: seed))
            let radius = 100.0

            var previousDistance = 0.0
            for (i, spawn) in spawns.enumerated() {
                let angle = atan2(Double(spawn.offsetYFraction), Double(spawn.offsetXFraction)) * 180 / .pi
                #expect(angle < -30 && angle > -60, "seed \(seed) satellite \(i): angle \(angle)° strays off the -45° trail")
                let distance = Double(spawn.offsetXFraction * spawn.offsetXFraction + spawn.offsetYFraction * spawn.offsetYFraction).squareRoot()
                #expect(distance > previousDistance, "chain must recede outward")
                previousDistance = distance
            }

            for (i, a) in spawns.enumerated() {
                for b in spawns.dropFirst(i + 1) {
                    let dx = Double(a.offsetXFraction - b.offsetXFraction) * radius
                    let dy = Double(a.offsetYFraction - b.offsetYFraction) * radius
                    let gap = (dx * dx + dy * dy).squareRoot()
                    // sizeFraction is of the bubble's diameter, so satellite radius = fraction × radius.
                    let radiusSum = (a.sizeFraction + b.sizeFraction) * radius
                    #expect(gap > radiusSum, "seed \(seed): satellites overlap")
                }
            }
        }
    }

    @MainActor
    @Test("ThumbsDownEffect satisfies the shared ReactionEffect contract")
    func thumbsDownSatisfiesContract() {
        assertReactionEffectContract(ThumbsDownEffect.self)
    }
}
