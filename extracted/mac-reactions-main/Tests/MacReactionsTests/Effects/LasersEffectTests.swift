import Testing
import Foundation
import CoreGraphics
@testable import MacReactions

@Suite("LasersSimulation")
struct LasersEffectTests {
    @Test("Hue cycle starts at the purple keyframe and stays in 0...1")
    func hueStartsAtPurpleAndStaysInRange() {
        #expect(abs(LaserHue.hue(at: 0) - LaserHue.keyframes[0]) < 0.0001)

        var t = 0.0
        while t <= LaserHue.period * 3 {
            let hue = LaserHue.hue(at: t)
            #expect(hue >= 0 && hue < 1)
            t += 0.05
        }
    }

    @Test("Hue cycle hits each keyframe in order at its step boundary")
    func hueHitsEachKeyframeInOrder() {
        for (index, keyframe) in LaserHue.keyframes.enumerated() {
            let elapsed = Double(index) * LaserHue.stepDuration
            #expect(abs(LaserHue.hue(at: elapsed) - keyframe) < 0.0001, "keyframe \(index)")
        }
    }

    @Test("Hue cycle loops back to its start after a full period")
    func hueLoopsAfterFullPeriod() {
        let start = LaserHue.hue(at: 0)
        let afterOnePeriod = LaserHue.hue(at: LaserHue.period)
        let afterTwoPeriods = LaserHue.hue(at: LaserHue.period * 2)
        #expect(abs(start - afterOnePeriod) < 0.0001)
        #expect(abs(start - afterTwoPeriods) < 0.0001)
    }

    @Test("Envelope fades in over fadeInDuration and holds at full alpha")
    func envelopeFadesIn() {
        #expect(LasersEnvelope.alpha(elapsed: 0, windDownElapsed: nil) == 0)
        #expect(LasersEnvelope.alpha(elapsed: LasersParams.fadeInDuration, windDownElapsed: nil) == 1)
        #expect(LasersEnvelope.alpha(elapsed: LasersParams.fadeInDuration + 2, windDownElapsed: nil) == 1)

        let mid = LasersEnvelope.alpha(elapsed: LasersParams.fadeInDuration / 2, windDownElapsed: nil)
        #expect(mid > 0 && mid < 1)
    }

    @Test("Envelope fades out over fadeOutDuration after wind-down and completes on schedule")
    func envelopeFadesOutAfterWindDown() {
        let windDownElapsed: TimeInterval = 5

        #expect(LasersEnvelope.alpha(elapsed: windDownElapsed, windDownElapsed: windDownElapsed) == 1)
        #expect(!LasersEnvelope.isComplete(elapsed: windDownElapsed, windDownElapsed: windDownElapsed))

        let midFade = LasersEnvelope.alpha(elapsed: windDownElapsed + LasersParams.fadeOutDuration / 2, windDownElapsed: windDownElapsed)
        #expect(midFade > 0 && midFade < 1)

        let fullyFaded = windDownElapsed + LasersParams.fadeOutDuration
        #expect(LasersEnvelope.alpha(elapsed: fullyFaded, windDownElapsed: windDownElapsed) == 0)
        #expect(LasersEnvelope.isComplete(elapsed: fullyFaded, windDownElapsed: windDownElapsed))
    }

    @Test("Same seed produces identical fog cloud parameters")
    func fogSpawnerDeterministicUnderSeed() {
        let a = RandomSource(seed: 42)
        let b = RandomSource(seed: 42)
        let cloudsA = (0..<10).map { _ in LaserFogSpawner.makeCloud(random: a) }
        let cloudsB = (0..<10).map { _ in LaserFogSpawner.makeCloud(random: b) }
        #expect(cloudsA == cloudsB)
    }

    @Test("Different seeds diverge for fog clouds")
    func fogSpawnerDifferentSeedsDiverge() {
        let a = RandomSource(seed: 1)
        let b = RandomSource(seed: 2)
        #expect(LaserFogSpawner.makeCloud(random: a) != LaserFogSpawner.makeCloud(random: b))
    }

    @Test("Fog clouds spawn within the lower two-thirds of frame")
    func fogSpawnerStaysInLowerTwoThirds() {
        let random = RandomSource(seed: 7)
        for _ in 0..<50 {
            let cloud = LaserFogSpawner.makeCloud(random: random)
            #expect(cloud.yFraction >= 0 && cloud.yFraction <= LasersParams.fogYFractionRange.upperBound)
        }
    }

    @Test("Fog cloud texture variant always picks a valid layout index")
    func fogSpawnerTextureVariantInBounds() {
        let random = RandomSource(seed: 13)
        for _ in 0..<50 {
            let cloud = LaserFogSpawner.makeCloud(random: random)
            #expect(cloud.textureVariant >= 0 && cloud.textureVariant < LasersParams.fogTextureVariantCount)
        }
    }

    @Test("Fog drift returns to its base position every full revolution")
    func fogDriftIsPeriodic() {
        let spawn = LaserFogSpawn(
            xFraction: 0.5, yFraction: 0.3, diameterFraction: 0.5,
            driftRadiusFraction: 0.1, driftSpeed: 0.1, driftPhase: 0, alpha: 0.3, textureVariant: 0
        )
        let size = CGSize(width: 800, height: 600)
        let start = LaserFogMotion.offset(elapsed: 0, spawn: spawn, size: size)
        let afterRevolution = LaserFogMotion.offset(elapsed: 1 / spawn.driftSpeed, spawn: spawn, size: size)
        #expect(abs(start.x - afterRevolution.x) < 0.01)
        #expect(abs(start.y - afterRevolution.y) < 0.01)
    }

    @Test("Same seed produces identical beam parameters")
    func beamSpawnerDeterministicUnderSeed() {
        let a = RandomSource(seed: 99)
        let b = RandomSource(seed: 99)
        let beamsA = (0..<10).map { _ in LaserBeamSpawner.makeBeam(random: a) }
        let beamsB = (0..<10).map { _ in LaserBeamSpawner.makeBeam(random: b) }
        #expect(beamsA == beamsB)
    }

    @Test("Different seeds diverge for beams")
    func beamSpawnerDifferentSeedsDiverge() {
        let a = RandomSource(seed: 3)
        let b = RandomSource(seed: 4)
        #expect(LaserBeamSpawner.makeBeam(random: a) != LaserBeamSpawner.makeBeam(random: b))
    }

    @Test("Beam flicker floors the sine wave's lower half at zero and stays within 0...1")
    func beamFlickerBounds() {
        let spawn = LaserBeamSpawn(
            baseAngle: 0, sweepSpeed: 0, lengthMultiplier: 0.8, widthFraction: 0.08,
            flickerFrequency: 0.25, flickerPhase: 0, alpha: 0.2
        )
        var t = 0.0
        var sawZero = false
        var sawPositive = false
        while t <= 8 {
            let flicker = LaserBeamMotion.flicker(elapsed: t, spawn: spawn)
            #expect(flicker >= 0 && flicker <= 1)
            if flicker == 0 { sawZero = true }
            if flicker > 0.5 { sawPositive = true }
            t += 0.05
        }
        #expect(sawZero, "flicker should floor to zero for real gaps, not just dim")
        #expect(sawPositive, "flicker should also reach full visibility")
    }

    @Test("Beam angle sweeps continuously with a positive sweep speed")
    func beamAngleSweeps() {
        let spawn = LaserBeamSpawn(
            baseAngle: 0, sweepSpeed: 1, lengthMultiplier: 0.8, widthFraction: 0.08,
            flickerFrequency: 0.25, flickerPhase: 0, alpha: 0.2
        )
        let early = LaserBeamMotion.angle(elapsed: 0.1, spawn: spawn)
        let later = LaserBeamMotion.angle(elapsed: 0.5, spawn: spawn)
        #expect(later > early)
    }

    @Test("Core pulse stays within its configured amplitude around 1.0")
    func corePulseBounds() {
        var t = 0.0
        while t <= 4 {
            let scale = LaserCoreMotion.pulseScale(elapsed: t)
            #expect(abs(scale - 1) <= LasersParams.corePulseAmplitude + 0.0001)
            t += 0.05
        }
    }

    @Test("Beam and fog cloud counts scale with intensity, clamped at a sane minimum")
    func countsScaleWithIntensity() {
        #expect(LasersParams.beamCount(intensity: 1.0) == LasersParams.baseBeamCount)
        #expect(LasersParams.fogCloudCount(intensity: 1.0) == LasersParams.baseFogCloudCount)
        #expect(LasersParams.beamCount(intensity: 2.0) > LasersParams.beamCount(intensity: 1.0))
        #expect(LasersParams.fogCloudCount(intensity: 2.0) > LasersParams.fogCloudCount(intensity: 1.0))
        #expect(LasersParams.beamCount(intensity: 0.25) >= 2)
        #expect(LasersParams.fogCloudCount(intensity: 0.25) >= 2)
    }

    @MainActor
    @Test("LasersEffect satisfies the shared ReactionEffect contract")
    func lasersSatisfiesContract() {
        assertReactionEffectContract(LasersEffect.self)
    }
}
