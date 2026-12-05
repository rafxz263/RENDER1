import Testing
import CoreGraphics
@testable import MacReactions

@Suite("FireworksSimulation")
struct FireworksEffectTests {
    private let frameSize = CGSize(width: 1000, height: 800)

    @Test("Rocket and spark counts scale with intensity, clamped to sane bounds")
    func countsScaleWithIntensity() {
        #expect(FireworksParams.scaledRocketCountRange(intensity: 1.0) == FireworksParams.rocketCountRange)
        #expect(FireworksParams.scaledRocketCountRange(intensity: 2.0).upperBound > FireworksParams.rocketCountRange.upperBound)
        #expect(FireworksParams.scaledRocketCountRange(intensity: 0.25).lowerBound >= 3)

        #expect(FireworksParams.scaledSparkCountRange(intensity: 2.0).upperBound > 900)
        #expect(FireworksParams.scaledSparkCountRange(intensity: 0.25).lowerBound >= 200)
    }

    @Test("Same seed produces an identical launch schedule")
    func deterministicUnderSeed() {
        let a = RandomSource(seed: 42)
        let b = RandomSource(seed: 42)
        let scheduleA = FireworksSpawner.makeLaunchSchedule(random: a, intensity: 1.0, size: frameSize)
        let scheduleB = FireworksSpawner.makeLaunchSchedule(random: b, intensity: 1.0, size: frameSize)
        #expect(scheduleA == scheduleB)
        #expect(!scheduleA.isEmpty)
    }

    @Test("Different seeds diverge")
    func differentSeedsDiverge() {
        let a = RandomSource(seed: 1)
        let b = RandomSource(seed: 2)
        let scheduleA = FireworksSpawner.makeLaunchSchedule(random: a, intensity: 1.0, size: frameSize)
        let scheduleB = FireworksSpawner.makeLaunchSchedule(random: b, intensity: 1.0, size: frameSize)
        #expect(scheduleA != scheduleB)
    }

    @Test("Launch schedule stays within the spec'd rocket count and cadence")
    func scheduleShapeMatchesSpec() {
        let random = RandomSource(seed: 7)
        let schedule = FireworksSpawner.makeLaunchSchedule(random: random, intensity: 1.0, size: frameSize)
        #expect(FireworksParams.rocketCountRange.contains(schedule.count))

        let sortedElapsed = schedule.map(\.launchElapsed).sorted()
        for pair in zip(sortedElapsed, sortedElapsed.dropFirst()) {
            let gap = pair.1 - pair.0
            // Every gap is either a cluster offset or a full cadence gap — never negative/zero.
            #expect(gap >= FireworksParams.clusterOffsetRange.lowerBound - 0.0001)
        }
    }

    @Test("Launch schedule guarantees a mid-volley cluster of tightly-spaced launches")
    func scheduleHasGuaranteedCluster() {
        // Run several seeds — the cluster's exact position/size varies, but every schedule must
        // contain a run of clusterSizeRange.lowerBound consecutive launches all inside
        // clusterOffsetRange of each other (the mid-run pile-up frames 05/07 show).
        for seed: UInt64 in [1, 7, 42, 99, 123] {
            let random = RandomSource(seed: seed)
            let schedule = FireworksSpawner.makeLaunchSchedule(random: random, intensity: 1.0, size: frameSize)
            let sortedElapsed = schedule.map(\.launchElapsed).sorted()
            let gaps = zip(sortedElapsed, sortedElapsed.dropFirst()).map { $0.1 - $0.0 }

            var longestTightRun = 1
            var currentRun = 1
            for gap in gaps {
                if gap <= FireworksParams.clusterOffsetRange.upperBound + 0.0001 {
                    currentRun += 1
                    longestTightRun = max(longestTightRun, currentRun)
                } else {
                    currentRun = 1
                }
            }
            #expect(longestTightRun >= FireworksParams.clusterSizeRange.lowerBound, "seed \(seed): longest tight run was \(longestTightRun)")
        }
    }

    @Test("Rocket position starts at zero and reaches exactly its burst height at flightDuration, for any frame size")
    func rocketReachesBurstHeight() {
        let launch = RocketLaunch(
            launchElapsed: 0,
            startXFraction: 0.5,
            launchSpeed: 600,
            tiltFraction: 0,
            flightDuration: RocketMotion.flightDuration(launchSpeed: 600, burstHeightPoints: 0.8 * 1400),
            burstHeightFraction: 0.8,
            hue: .gold,
            twoTone: false,
            sparkCount: 150,
            burstRadius: 200
        )
        // A slow rocket (launchSpeedRange's lower bound) against a tall frame — the case a literal
        // ballistic solve at a fixed deceleration can fail to reach before apex.
        let tallFrame = CGSize(width: 1000, height: 1400)
        let start = RocketMotion.position(elapsed: 0, launch: launch, size: tallFrame)
        let burst = RocketMotion.position(elapsed: launch.flightDuration, launch: launch, size: tallFrame)
        #expect(start.y == 0)
        #expect(abs(burst.y - 0.8 * 1400) < 0.01)
    }

    @Test("Rocket position drifts horizontally toward its tilt direction as it climbs")
    func rocketPositionDrifts() {
        let launch = RocketLaunch(
            launchElapsed: 0,
            startXFraction: 0.5,
            launchSpeed: 700,
            tiltFraction: 0.1,
            flightDuration: 0.8,
            burstHeightFraction: 0.65,
            hue: .gold,
            twoTone: false,
            sparkCount: 150,
            burstRadius: 200
        )
        let start = RocketMotion.position(elapsed: 0, launch: launch, size: frameSize)
        let end = RocketMotion.position(elapsed: launch.flightDuration, launch: launch, size: frameSize)
        #expect(start.y == 0)
        #expect(end.x > start.x)
    }

    @Test("Sphere-sampled spark directions cluster toward the rim (denser edge, sparse center)")
    func sparkDirectionsAreRimBiased() {
        let random = RandomSource(seed: 123)
        let sparks = FireworksSpawner.makeBurstSparks(random: random, count: 2000, burstRadius: 300, twoTone: false)
        let magnitudes = sparks.map { (($0.dirX * $0.dirX) + ($0.dirY * $0.dirY)).squareRoot() }
        let mean = magnitudes.reduce(0, +) / Double(magnitudes.count)
        // A uniform 2D disk sample would average ~0.67; sphere-projected sampling should skew
        // noticeably higher toward the rim.
        #expect(mean > 0.75)
    }

    @Test("Two-tone bursts mark only their innermost sparks as core; single-hue bursts never do")
    func twoToneCoreMarking() {
        let random = RandomSource(seed: 9)
        let twoToneSparks = FireworksSpawner.makeBurstSparks(random: random, count: 500, burstRadius: 300, twoTone: true)
        #expect(twoToneSparks.contains { $0.isCore })
        #expect(twoToneSparks.contains { !$0.isCore })

        let singleHueSparks = FireworksSpawner.makeBurstSparks(random: random, count: 500, burstRadius: 300, twoTone: false)
        #expect(!singleHueSparks.contains { $0.isCore })
    }

    @Test("Spark offset is zero at birth and droops under gravity as it ages")
    func sparkOffsetDroops() {
        let spark = BurstSpark(
            dirX: 0,
            dirY: 1,
            travelDistance: 200,
            outDecelDuration: 0.35,
            gravity: -80,
            twinkleDuration: 1.5,
            twinklePhase: 0,
            sizeScale: 1,
            streakLengthRatio: 1.0,
            isCore: false
        )
        let birth = SparkMotion.offset(elapsed: 0, spark: spark)
        #expect(birth == .zero)

        let early = SparkMotion.offset(elapsed: 0.3, spark: spark)
        let late = SparkMotion.offset(elapsed: 1.2, spark: spark)
        // Gravity keeps pulling down for the spark's whole life, even after outward motion settles.
        #expect(late.y < early.y)
    }

    @Test("Spark alpha fades to zero by its twinkle duration and stays within 0...1")
    func sparkAlphaFadesOut() {
        let spark = BurstSpark(
            dirX: 0.5,
            dirY: 0.5,
            travelDistance: 150,
            outDecelDuration: 0.35,
            gravity: -80,
            twinkleDuration: 1.5,
            twinklePhase: 2.1,
            sizeScale: 1,
            streakLengthRatio: 1.0,
            isCore: false
        )
        var t = 0.0
        while t < 2.0 {
            let alpha = SparkMotion.alpha(elapsed: t, spark: spark)
            #expect(alpha >= 0 && alpha <= 1.0001)
            t += 0.05
        }
        #expect(SparkMotion.alpha(elapsed: spark.twinkleDuration, spark: spark) == 0)
    }

    @Test("Spark alpha holds near-full brightness through the early hold window")
    func sparkAlphaHoldsBrightBeforeFading() {
        let spark = BurstSpark(
            dirX: 0.5,
            dirY: 0.5,
            travelDistance: 150,
            outDecelDuration: 0.35,
            gravity: -80,
            twinkleDuration: 2.0,
            twinklePhase: 0,
            sizeScale: 1,
            streakLengthRatio: 1.0,
            isCore: false
        )
        // Within the hold window the envelope is 1 (flicker floor 0.78-1.0) — never the deep dip
        // a continuous from-birth fade would allow at the same point.
        let holdAlpha = SparkMotion.alpha(elapsed: 0.3, spark: spark)
        #expect(holdAlpha >= 0.78 - 0.0001)
    }

    @Test("Spark velocity direction matches launch direction at birth and falls under gravity late")
    func sparkVelocityMatchesMotion() {
        let spark = BurstSpark(
            dirX: 0,
            dirY: 1,
            travelDistance: 200,
            outDecelDuration: 0.35,
            gravity: -80,
            twinkleDuration: 2.0,
            twinklePhase: 0,
            sizeScale: 1,
            streakLengthRatio: 4.0,
            isCore: false
        )
        let birthVelocity = SparkMotion.velocity(elapsed: 0, spark: spark)
        #expect(birthVelocity.x == 0)
        #expect(birthVelocity.y > 0, "should launch upward, matching dirY=1")

        // Long after outward motion has settled, only gravity remains — falling straight down.
        let lateVelocity = SparkMotion.velocity(elapsed: 1.5, spark: spark)
        #expect(lateVelocity.x == 0)
        #expect(lateVelocity.y < 0, "should be falling by the time outward motion has settled")
    }

    @Test("Streak length ratio tiers by radial magnitude: dots near center, long streaks at the rim")
    func streakLengthRatioTiersByMagnitude() {
        let random = RandomSource(seed: 321)
        let sparks = FireworksSpawner.makeBurstSparks(random: random, count: 3000, burstRadius: 300, twoTone: false)
        for spark in sparks {
            let magnitude = ((spark.dirX * spark.dirX) + (spark.dirY * spark.dirY)).squareRoot()
            if magnitude < FireworksParams.streakMidMagnitudeThreshold {
                #expect(spark.streakLengthRatio == FireworksParams.streakLengthRatioDot)
            } else if magnitude < FireworksParams.streakOuterMagnitudeThreshold {
                #expect(spark.streakLengthRatio == FireworksParams.streakLengthRatioMid)
            } else {
                #expect(spark.streakLengthRatio == FireworksParams.streakLengthRatioOuter)
            }
        }
        // With rim-biased sampling, most of a large batch should land in the outer streak tier.
        let outerCount = sparks.filter { $0.streakLengthRatio == FireworksParams.streakLengthRatioOuter }.count
        #expect(outerCount > sparks.count / 2)
    }

    @Test("Reduce-motion schedule stays within 2...3 gentle bursts")
    func reduceMotionScheduleShape() {
        let random = RandomSource(seed: 55)
        let schedule = FireworksSpawner.makeReduceMotionSchedule(random: random, size: frameSize)
        #expect(FireworksParams.reduceMotionBurstCountRange.contains(schedule.count))
        #expect(schedule.first?.startElapsed == 0)
    }

    @MainActor
    @Test("FireworksEffect satisfies the shared ReactionEffect contract")
    func fireworksSatisfiesContract() {
        assertReactionEffectContract(FireworksEffect.self)
    }
}
