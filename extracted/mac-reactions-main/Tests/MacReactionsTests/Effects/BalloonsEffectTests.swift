import Testing
import CoreGraphics
@testable import MacReactions

@Suite("BalloonsSimulation")
struct BalloonsEffectTests {
    @Test("Balloon count interpolates from the reference's anchor points")
    func balloonCountScalesWithIntensity() {
        #expect(BalloonsParams.balloonCount(intensity: 0.5) == 8)
        #expect(BalloonsParams.balloonCount(intensity: 2.0) == 24)
        #expect(BalloonsParams.baseCountRange.contains(BalloonsParams.balloonCount(intensity: 1.0)))
    }

    @Test("Same seed produces an identical spawn schedule")
    func deterministicUnderSeed() {
        let a = RandomSource(seed: 42)
        let b = RandomSource(seed: 42)
        let scheduleA = BalloonsSpawner.makeSchedule(count: 14, random: a, paletteCount: 7, reduceMotion: false)
        let scheduleB = BalloonsSpawner.makeSchedule(count: 14, random: b, paletteCount: 7, reduceMotion: false)
        #expect(scheduleA == scheduleB)
    }

    @Test("Different seeds diverge")
    func differentSeedsDiverge() {
        let a = RandomSource(seed: 1)
        let b = RandomSource(seed: 2)
        let scheduleA = BalloonsSpawner.makeSchedule(count: 14, random: a, paletteCount: 7, reduceMotion: false)
        let scheduleB = BalloonsSpawner.makeSchedule(count: 14, random: b, paletteCount: 7, reduceMotion: false)
        #expect(scheduleA != scheduleB)
    }

    @Test("Spawn delays stagger evenly across the spawn window instead of clumping")
    func spawnDelaysStratifyAcrossWindow() {
        let random = RandomSource(seed: 7)
        let schedule = BalloonsSpawner.makeSchedule(count: 14, random: random, paletteCount: 7, reduceMotion: false)
        let delays = schedule.map(\.spawnDelay).sorted()

        #expect((delays.first ?? -1) >= 0)
        #expect((delays.last ?? .infinity) <= BalloonsParams.spawnWindow)

        let binWidth = BalloonsParams.spawnWindow / Double(schedule.count)
        for (earlier, later) in zip(delays, delays.dropFirst()) {
            #expect(later - earlier <= binWidth * 2)
        }
    }

    @Test("Reduce-motion schedule holds to the calm-variant count with no sway or tilt")
    func reduceMotionScheduleIsCalm() {
        let random = RandomSource(seed: 3)
        let schedule = BalloonsSpawner.makeSchedule(
            count: BalloonsParams.reduceMotionCount,
            random: random,
            paletteCount: 7,
            reduceMotion: true
        )
        #expect(schedule.count == BalloonsParams.reduceMotionCount)
        #expect(schedule.allSatisfy { $0.swayAmplitude == 0 && $0.tiltAmplitude == 0 })
    }

    @Test("Reduce-motion count is smaller than a standard-intensity play")
    func reduceMotionCountIsSmaller() {
        #expect(BalloonsParams.reduceMotionCount < BalloonsParams.balloonCount(intensity: 1.0))
    }

    @Test("Rise is a steady climb, not an accelerating one")
    func riseIsLinear() {
        let atOneSecond = BalloonsMotion.riseY(startY: 0, elapsed: 1, speed: 100)
        let atTwoSeconds = BalloonsMotion.riseY(startY: 0, elapsed: 2, speed: 100)
        #expect(atOneSecond == 100)
        #expect(atTwoSeconds == 200)
    }

    @Test("Sway offset never exceeds its amplitude")
    func swayOffsetBounds() {
        let amplitude: CGFloat = 20
        var t = 0.0
        while t <= 4.0 {
            let offset = BalloonsMotion.swayOffsetX(elapsed: t, amplitude: amplitude, frequency: 0.4, phase: 0)
            #expect(abs(offset) <= amplitude + 0.0001)
            t += 0.1
        }
    }

    @Test("Tilt is phase-locked to the sway's velocity, peaking where sway itself crosses zero")
    func tiltTracksSwayVelocity() {
        let tilt = BalloonsMotion.tiltRotation(elapsed: 0, amplitude: 0.1, frequency: 0.4, phase: 0)
        #expect(abs(tilt - 0.1) < 0.0001)
    }

    @Test("A balloon has not exited until its bottom edge clears the top of the scene")
    func exitBoundary() {
        #expect(!BalloonsMotion.hasExitedTop(y: 700, halfHeight: 40, sceneHeight: 720))
        #expect(BalloonsMotion.hasExitedTop(y: 800, halfHeight: 40, sceneHeight: 720))
    }

    @Test("A speed fraction crosses proportionally larger scenes in the same time, at any scene height")
    func resolvedSpeedIsHeightInvariant() {
        let fraction = 0.28
        for sceneHeight: CGFloat in [400, 720, 1080, 1440] {
            let speed = BalloonsMotion.resolvedSpeed(speedFraction: fraction, sceneHeight: sceneHeight)
            let crossingTime = Double(sceneHeight) / speed
            #expect(abs(crossingTime - 1 / fraction) < 0.0001)
        }
    }

    @Test("Balloons below the depth threshold are flagged as the dimmer back layer")
    func depthThresholdSplitsFrontAndBack() {
        let random = RandomSource(seed: 11)
        let schedule = BalloonsSpawner.makeSchedule(count: 30, random: random, paletteCount: 7, reduceMotion: false)
        #expect(schedule.contains { $0.isBackLayer })
        #expect(schedule.contains { !$0.isBackLayer })
        for spawn in schedule {
            #expect(spawn.isBackLayer == (spawn.scale < BalloonsParams.depthScaleThreshold))
        }
    }

    @MainActor
    @Test("BalloonsEffect satisfies the shared ReactionEffect contract")
    func balloonsSatisfiesContract() {
        assertReactionEffectContract(BalloonsEffect.self)
    }
}
