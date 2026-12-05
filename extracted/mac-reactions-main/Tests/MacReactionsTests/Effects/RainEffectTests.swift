import Testing
import CoreGraphics
@testable import MacReactions

@Suite("RainSimulation")
struct RainEffectTests {
    @Test("Same seed produces identical band layout and streak parameters")
    func deterministicUnderSeed() {
        let a = RandomSource(seed: 42)
        let b = RandomSource(seed: 42)
        let bandsA = RainBandLayout.makeBands(random: a, sceneWidth: 1000)
        let bandsB = RainBandLayout.makeBands(random: b, sceneWidth: 1000)
        #expect(bandsA == bandsB)

        let streaksA = (0..<20).map { _ in RainSpawner.makeStreak(layer: .near, random: a, bands: bandsA, sceneWidth: 1000) }
        let streaksB = (0..<20).map { _ in RainSpawner.makeStreak(layer: .near, random: b, bands: bandsB, sceneWidth: 1000) }
        #expect(streaksA == streaksB)
    }

    @Test("Different seeds diverge")
    func differentSeedsDiverge() {
        let a = RandomSource(seed: 1)
        let b = RandomSource(seed: 2)
        let bandsA = RainBandLayout.makeBands(random: a, sceneWidth: 1000)
        let bandsB = RainBandLayout.makeBands(random: b, sceneWidth: 1000)
        #expect(bandsA != bandsB)
    }

    @Test("Band layout produces the configured band count, all within the scene width")
    func bandLayoutCoversScene() {
        let random = RandomSource(seed: 7)
        let bands = RainBandLayout.makeBands(random: random, sceneWidth: 1200)
        #expect(bands.count == RainParams.bandCount)
        for band in bands {
            #expect(band.centerX >= 0 && band.centerX <= 1200)
            #expect(RainParams.bandWidthRange.contains(band.width))
        }
    }

    @Test("A drifting band wraps back onto the visible width instead of vanishing")
    func bandDriftWraps() {
        let band = RainBand(centerX: 990, width: 100, driftSpeed: 50)
        let advanced = band.advanced(by: 10, sceneWidth: 1000)
        // 990 + 500 would run far past the right edge; wrapping brings it back near the left.
        #expect(advanced.centerX < 1000)
    }

    @Test("Spawn X lands inside a band's span the vast majority of the time")
    func spawnXBiasesIntoBands() {
        let random = RandomSource(seed: 11)
        let bands = RainBandLayout.makeBands(random: random, sceneWidth: 1000)
        var insideBand = 0
        let samples = 500
        for _ in 0..<samples {
            let x = RainBandLayout.spawnX(bands: bands, random: random, sceneWidth: 1000)
            if bands.contains(where: { x >= $0.centerX - $0.width / 2 && x <= $0.centerX + $0.width / 2 }) {
                insideBand += 1
            }
        }
        // Only `unbandedSpawnProbability` of draws should ever land outside every band, so the
        // observed miss rate should stay close to that (allow slack for band overlap/edges).
        #expect(Double(insideBand) / Double(samples) > 1 - RainParams.unbandedSpawnProbability - 0.05)
    }

    @Test("Near layer is longer, faster, and more opaque than far")
    func nearLayerReadsCloserThanFar() {
        #expect(RainLayer.near.speedRange.lowerBound > RainLayer.far.speedRange.upperBound)
        #expect(RainLayer.near.lengthRange.lowerBound > RainLayer.far.lengthRange.upperBound)
        #expect(RainLayer.near.opacityRange.lowerBound > RainLayer.far.opacityRange.upperBound)
    }

    @Test("Velocity falls mostly downward with a small consistent horizontal lean")
    func velocityLeansSlightly() {
        let velocity = RainMotion.velocity(speed: 1000, angleDegrees: 6, leanSign: 1)
        #expect(velocity.dy < 0)
        #expect(velocity.dx > 0)
        #expect(abs(velocity.dx) < abs(velocity.dy))

        let mirrored = RainMotion.velocity(speed: 1000, angleDegrees: 6, leanSign: -1)
        #expect(mirrored.dx == -velocity.dx)
    }

    @Test("Streak rotation aligns the sprite's long axis with straight-down fall")
    func rotationAlignsWithStraightDownFall() {
        let velocity = CGVector(dx: 0, dy: -1000)
        let rotation = RainMotion.rotation(for: velocity)
        // A streak's local +y (unrotated) points straight up; falling straight down needs a
        // half-turn so the opaque tip leads.
        #expect(abs(abs(rotation) - .pi) < 0.0001)
    }

    @Test("Birth rate holds steady, then tapers linearly to zero, then stays at zero")
    func birthRateEnvelope() {
        #expect(RainMotion.birthRateMultiplier(elapsed: 0) == 1)
        #expect(RainMotion.birthRateMultiplier(elapsed: RainParams.steadyDuration) == 1)

        let mid = RainMotion.birthRateMultiplier(elapsed: RainParams.steadyDuration + RainParams.taperDuration / 2)
        #expect(abs(mid - 0.5) < 0.0001)

        #expect(RainMotion.birthRateMultiplier(elapsed: RainParams.steadyDuration + RainParams.taperDuration) == 0)
        #expect(RainMotion.birthRateMultiplier(elapsed: RainParams.steadyDuration + RainParams.taperDuration + 5) == 0)
    }

    @Test("Bottom fade stays fully opaque above the fade band, then eases to zero at the frame edge")
    func bottomFadeCurve() {
        #expect(RainMotion.bottomFadeAlpha(yFraction: 1.0) == 1)
        #expect(RainMotion.bottomFadeAlpha(yFraction: RainParams.bottomFadeFraction) == 1)
        #expect(RainMotion.bottomFadeAlpha(yFraction: 0) == 0)

        let mid = RainMotion.bottomFadeAlpha(yFraction: RainParams.bottomFadeFraction / 2)
        #expect(mid > 0 && mid < 1)
    }

    @MainActor
    @Test("RainEffect satisfies the shared ReactionEffect contract")
    func rainSatisfiesContract() {
        assertReactionEffectContract(RainEffect.self)
    }
}
