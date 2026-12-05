import Testing
import CoreGraphics
@testable import MacReactions

@Suite("ThumbsUpSimulation")
struct ThumbsUpEffectTests {
    @Test("Pop scale starts small, overshoots past 1, then settles exactly at 1")
    func popScaleOvershootsThenSettles() {
        #expect(abs(ThumbsUpMotion.popScale(progress: 0) - ThumbsUpParams.popScaleStart) < 0.0001)
        #expect(abs(ThumbsUpMotion.popScale(progress: 1) - 1) < 0.0001)

        var peak = 0.0
        var t = 0.0
        while t <= 1.0 {
            peak = max(peak, ThumbsUpMotion.popScale(progress: t))
            t += 0.01
        }
        #expect(peak > 1.0, "the spring should overshoot past the settled scale of 1.0")
        #expect(peak < 1.2, "the overshoot should read as ~1.1, not a wild bounce")
    }

    @Test("Pop tilt wiggles -8° -> +4° -> 0°")
    func popTiltWiggle() {
        #expect(ThumbsUpMotion.popTiltDegrees(progress: 0) == ThumbsUpParams.tiltStartDegrees)
        #expect(abs(ThumbsUpMotion.popTiltDegrees(progress: 0.5) - ThumbsUpParams.tiltMidDegrees) < 0.0001)
        #expect(abs(ThumbsUpMotion.popTiltDegrees(progress: 1) - ThumbsUpParams.tiltEndDegrees) < 0.0001)
    }

    @Test("Glow expands and fades across the pop window")
    func glowExpandsAndFades() {
        #expect(ThumbsUpMotion.glowScale(progress: 0) == 1)
        #expect(ThumbsUpMotion.glowScale(progress: 1) == ThumbsUpParams.glowDiameterMultiple)
        #expect(ThumbsUpMotion.glowAlpha(progress: 0) == 1)
        #expect(ThumbsUpMotion.glowAlpha(progress: 1) == 0)
        #expect(ThumbsUpMotion.glowAlpha(progress: 0.5) < 1 && ThumbsUpMotion.glowAlpha(progress: 0.5) > 0)
    }

    @Test("Idle float stays bounded and starts at zero")
    func idleFloatBounded() {
        #expect(ThumbsUpMotion.idleFloatOffset(elapsed: 0) == 0)

        var t = 0.0
        while t <= 5.0 {
            let offset = ThumbsUpMotion.idleFloatOffset(elapsed: t)
            #expect(abs(offset) <= ThumbsUpParams.floatAmplitude + 0.0001)
            t += 0.1
        }
    }

    @Test("Exit grows and fades away")
    func exitGrowsAndFades() {
        #expect(ThumbsUpMotion.exitScale(progress: 0) == 1)
        #expect(ThumbsUpMotion.exitScale(progress: 1) == ThumbsUpParams.exitScaleEnd)
        #expect(ThumbsUpMotion.exitAlpha(progress: 0) == 1)
        #expect(ThumbsUpMotion.exitAlpha(progress: 1) == 0)
    }

    @Test("Reduce-motion crossfade ramps 0 -> 1 monotonically")
    func crossfadeRampsUp() {
        #expect(ThumbsUpMotion.crossfadeAlpha(progress: 0) == 0)
        #expect(ThumbsUpMotion.crossfadeAlpha(progress: 1) == 1)

        var previous = -1.0
        var t = 0.0
        while t <= 1.0 {
            let value = ThumbsUpMotion.crossfadeAlpha(progress: t)
            #expect(value >= previous)
            previous = value
            t += 0.05
        }
    }

    @Test("Bubble size multiplier is neutral at intensity 1 and bounded to ±10% at the extremes")
    func bubbleSizeMultiplierRange() {
        #expect(ThumbsUpParams.bubbleSizeMultiplier(intensity: 1.0) == 1.0)
        #expect(abs(ThumbsUpParams.bubbleSizeMultiplier(intensity: 2.0) - 1.1) < 0.0001)
        #expect(abs(ThumbsUpParams.bubbleSizeMultiplier(intensity: 0.25) - 0.9) < 0.0001)
    }

    @MainActor
    @Test("ThumbsUpEffect satisfies the shared ReactionEffect contract")
    func thumbsUpSatisfiesContract() {
        assertReactionEffectContract(ThumbsUpEffect.self)
    }

    @Test("Same seed produces identical satellite parameters")
    func satelliteSpawnDeterministic() {
        let a = RandomSource(seed: 7)
        let b = RandomSource(seed: 7)
        let satellitesA = (0..<3).map { ThumbsUpSatelliteSpawner.makeSatellite(index: $0, random: a) }
        let satellitesB = (0..<3).map { ThumbsUpSatelliteSpawner.makeSatellite(index: $0, random: b) }
        #expect(satellitesA == satellitesB)
    }

    @Test("Satellites form one bottom-right diagonal chain with no possible overlap, across seeds")
    func satelliteSlotsAreDistinctAndLowerRight() {
        let bubbleRadius: CGFloat = 100
        for seed in UInt64(1)...30 {
            let random = RandomSource(seed: seed)
            let satellites = (0..<3).map { ThumbsUpSatelliteSpawner.makeSatellite(index: $0, random: random) }

            for (i, a) in satellites.enumerated() {
                // Tight around the -45° diagonal even at maximum jitter — a wide fan reads as
                // "one right, one down" instead of a single trailing chain.
                #expect(a.angleDegrees < -30 && a.angleDegrees > -65, "seed \(seed): angle \(a.angleDegrees)° off the trail")
                for b in satellites.dropFirst(i + 1) {
                    let pa = ThumbsUpMotion.satelliteBasePosition(spawn: a, bubbleRadius: bubbleRadius)
                    let pb = ThumbsUpMotion.satelliteBasePosition(spawn: b, bubbleRadius: bubbleRadius)
                    let centerDistance = ((pa.x - pb.x) * (pa.x - pb.x) + (pa.y - pb.y) * (pa.y - pb.y)).squareRoot()
                    let radiusSum = (a.sizeFraction + b.sizeFraction) * bubbleRadius // diameters/2 summed = fractions × radius
                    #expect(centerDistance > radiusSum, "seed \(seed): satellites overlap")
                }
            }
        }
    }

    @Test("Satellite travel accumulates outward along its own angle")
    func satelliteTravelMovesLowerRight() {
        let spawn = ThumbsUpSatelliteSpawn(
            sizeFraction: 0.15,
            distanceFraction: 1.4,
            angleDegrees: -45,
            travelSpeedFraction: 0.2,
            driftFrequencyX: 0.2,
            driftFrequencyY: 0.25,
            driftPhase: 0
        )
        let early = ThumbsUpMotion.satelliteTravelOffset(elapsed: 0.5, spawn: spawn, bubbleRadius: 100)
        let late = ThumbsUpMotion.satelliteTravelOffset(elapsed: 2.0, spawn: spawn, bubbleRadius: 100)
        #expect(early.x > 0 && early.y < 0, "travel heads lower-right")
        #expect(late.x > early.x && late.y < early.y, "travel keeps accumulating")
        #expect(ThumbsUpMotion.satelliteTravelOffset(elapsed: -1, spawn: spawn, bubbleRadius: 100) == .zero)
    }

    @Test("Satellite base position sits outside the main bubble's radius")
    func satelliteBasePositionClearsBubble() {
        let spawn = ThumbsUpSatelliteSpawn(
            sizeFraction: 0.15,
            distanceFraction: 1.4,
            angleDegrees: -45,
            travelSpeedFraction: 0.2,
            driftFrequencyX: 0.2,
            driftFrequencyY: 0.25,
            driftPhase: 0
        )
        let bubbleRadius: CGFloat = 50
        let position = ThumbsUpMotion.satelliteBasePosition(spawn: spawn, bubbleRadius: bubbleRadius)
        let distanceFromCenter = (position.x * position.x + position.y * position.y).squareRoot()
        #expect(distanceFromCenter > bubbleRadius, "a satellite should sit clear of the main bubble, not overlapping it")
        // Negative angle in SpriteKit's y-up space means below center — the lower-right sweep
        // the reference shows its trailing satellites in.
        #expect(position.x > 0)
        #expect(position.y < 0)
    }

    @Test("Satellite fade-in starts transparent and reaches fully opaque")
    func satelliteFadeInCurve() {
        #expect(ThumbsUpMotion.satelliteFadeInAlpha(elapsed: 0) == 0)
        #expect(ThumbsUpMotion.satelliteFadeInAlpha(elapsed: ThumbsUpParams.satelliteFadeInDuration) == 1)
        let mid = ThumbsUpMotion.satelliteFadeInAlpha(elapsed: ThumbsUpParams.satelliteFadeInDuration / 2)
        #expect(mid > 0 && mid < 1)
    }

    @Test("Satellite drift stays bounded and starts at a fixed offset")
    func satelliteDriftBounded() {
        let spawn = ThumbsUpSatelliteSpawn(
            sizeFraction: 0.15,
            distanceFraction: 1.4,
            angleDegrees: -45,
            travelSpeedFraction: 0.2,
            driftFrequencyX: 0.3,
            driftFrequencyY: 0.22,
            driftPhase: 1.2
        )
        var t = 0.0
        while t <= 5.0 {
            let offset = ThumbsUpMotion.satelliteDriftOffset(elapsed: t, spawn: spawn)
            #expect(abs(offset.x) <= ThumbsUpParams.satelliteDriftAmplitude + 0.0001)
            #expect(abs(offset.y) <= ThumbsUpParams.satelliteDriftAmplitude + 0.0001)
            t += 0.1
        }
    }
}
