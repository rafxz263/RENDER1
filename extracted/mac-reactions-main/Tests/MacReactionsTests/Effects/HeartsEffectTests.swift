import Testing
import CoreGraphics
@testable import MacReactions

@Suite("HeartsSimulation")
struct HeartsEffectTests {
    @Test("Heart count scales linearly with intensity")
    func heartCountScalesWithIntensity() {
        #expect(HeartsParams.heartCount(intensity: 1.0) == HeartsParams.baseHeartCount)
        #expect(HeartsParams.heartCount(intensity: 2.0) == HeartsParams.baseHeartCount * 2)
        #expect(HeartsParams.heartCount(intensity: 0.25) == Int((Double(HeartsParams.baseHeartCount) * 0.25).rounded()))
    }

    @Test("Same seed produces identical heart spawns")
    func deterministicUnderSeed() {
        let a = RandomSource(seed: 42)
        let b = RandomSource(seed: 42)
        let heartsA = (0..<8).map { HeartsSpawner.makeHeart(index: $0, random: a) }
        let heartsB = (0..<8).map { HeartsSpawner.makeHeart(index: $0, random: b) }
        #expect(heartsA == heartsB)
    }

    @Test("Different seeds diverge")
    func differentSeedsDiverge() {
        let a = RandomSource(seed: 1)
        let b = RandomSource(seed: 2)
        let heartA = HeartsSpawner.makeHeart(index: 0, random: a)
        let heartB = HeartsSpawner.makeHeart(index: 0, random: b)
        #expect(heartA != heartB)
    }

    @Test("Spawn delays stagger roughly staggerInterval apart, in index order")
    func spawnDelaysStagger() {
        let random = RandomSource(seed: 7)
        let hearts = (0..<6).map { HeartsSpawner.makeHeart(index: $0, random: random) }
        for index in 1..<hearts.count {
            let gap = hearts[index].spawnDelay - hearts[index - 1].spawnDelay
            #expect(abs(gap - HeartsParams.staggerInterval) < 0.15)
        }
    }

    @Test("Vertical position rises linearly with rise speed")
    func verticalPositionRises() {
        let y0 = HeartsMotion.positionY(spawnY: 50, riseSpeed: 80, ageSinceSpawn: 0)
        let y1 = HeartsMotion.positionY(spawnY: 50, riseSpeed: 80, ageSinceSpawn: 1)
        #expect(y0 == 50)
        #expect(y1 == 130)
    }

    @Test("A worst-case heart (slowest speed, lowest spawn) still finishes with headroom before the engine's grace-timeout force-cleanup")
    func worstCaseHeartFadesWithinReferenceTiming() {
        let frameHeight = 720.0
        let slowestSpeed = HeartsParams.riseSpeedFractionRange.lowerBound * frameHeight
        let distance = (HeartsParams.fadeEndHeightFraction - HeartsParams.spawnYFractionRange.lowerBound) * frameHeight
        let timeToFullyFade = distance / slowestSpeed
        let lastSpawnDelay = Double(HeartsParams.baseHeartCount - 1) * HeartsParams.staggerInterval
        // HeartsEffect.defaultDuration is 4.5s (windDown fires then); the engine force-cleans 8s
        // after that if an effect never finishes. Even the combined worst case (last heart
        // spawned, slowest speed, lowest start) must clear with real margin, not just technically
        // avoid the timeout.
        let defaultDuration = 4.5
        #expect(lastSpawnDelay + timeToFullyFade < defaultDuration + 6)
    }

    @Test("Wobble offset stays within amplitude and starts at zero phase")
    func wobbleOffsetBounds() {
        #expect(HeartsMotion.wobbleOffset(ageSinceSpawn: 0, frequency: 0.5, phase: 0) == 0)
        var t = 0.0
        while t <= 4.0 {
            let offset = HeartsMotion.wobbleOffset(ageSinceSpawn: t, frequency: 0.5, phase: 0)
            #expect(abs(offset) <= HeartsParams.wobbleAmplitude + 0.0001)
            t += 0.1
        }
    }

    @Test("Pop-in scale starts near 0.3 and settles at 1.0")
    func popScaleRange() {
        let start = HeartsMotion.popScale(ageSinceSpawn: 0)
        let end = HeartsMotion.popScale(ageSinceSpawn: HeartsParams.popInDuration)
        #expect(abs(start - HeartsParams.popInStartScale) < 0.0001)
        #expect(abs(end - 1.0) < 0.0001)
    }

    @Test("Growth scale increases from 1.0 to 1 + growthFactor across height progress")
    func growthScaleRange() {
        #expect(HeartsMotion.growthScale(heightProgress: 0) == 1)
        let end = HeartsMotion.growthScale(heightProgress: 1)
        #expect(abs(end - (1 + HeartsParams.growthFactor)) < 0.0001)
    }

    @Test("Fade alpha stays opaque until the fade window, then eases to zero")
    func fadeAlphaCurve() {
        #expect(HeartsMotion.fadeAlpha(heightFraction: 0.0) == 1)
        #expect(HeartsMotion.fadeAlpha(heightFraction: HeartsParams.fadeStartHeightFraction) == 1)
        #expect(HeartsMotion.fadeAlpha(heightFraction: HeartsParams.fadeEndHeightFraction) == 0)

        let mid = HeartsMotion.fadeAlpha(heightFraction: (HeartsParams.fadeStartHeightFraction + HeartsParams.fadeEndHeightFraction) / 2)
        #expect(mid > 0 && mid < 1)
    }

    @Test("Reduce-motion alpha fades in, holds at 1, then fades out to 0")
    func reduceMotionAlphaCurve() {
        #expect(HeartsMotion.reduceMotionAlpha(ageSinceSpawn: -0.1) == 0)
        #expect(HeartsMotion.reduceMotionAlpha(ageSinceSpawn: 0) == 0)
        #expect(HeartsMotion.reduceMotionAlpha(ageSinceSpawn: HeartsParams.reduceMotionFadeInDuration) == 1)
        #expect(HeartsMotion.reduceMotionAlpha(ageSinceSpawn: HeartsParams.reduceMotionFadeInDuration + 1) == 1)
        #expect(HeartsMotion.reduceMotionAlpha(ageSinceSpawn: HeartsParams.reduceMotionCycleDuration) == 0)
    }

    @MainActor
    @Test("Reduce-motion spawns a fixed count no larger than a standard run's count")
    func reduceMotionHeartCountIsSmaller() {
        #expect(HeartsParams.reduceMotionHeartCount == 3)
        #expect(HeartsParams.reduceMotionHeartCount <= HeartsParams.heartCount(intensity: 1.0))
    }

    @MainActor
    @Test("HeartsEffect satisfies the shared ReactionEffect contract")
    func heartsSatisfiesContract() {
        assertReactionEffectContract(HeartsEffect.self)
    }
}
