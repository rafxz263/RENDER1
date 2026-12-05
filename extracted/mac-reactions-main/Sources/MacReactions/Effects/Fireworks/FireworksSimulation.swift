import Foundation
import CoreGraphics

/// Tunable constants for the fireworks simulation, kept as pure data so they're unit-testable
/// without a live SpriteKit scene.
enum FireworksParams {
    static let rocketCountRange: ClosedRange<Int> = 6...9
    static let cadenceRange: ClosedRange<Double> = 0.5...1.0
    static let firstLaunchDelayRange: ClosedRange<Double> = 0.15...0.4
    /// A guaranteed 3–4 rocket pile-up mid-volley: evenly-cadenced launches rarely produce enough
    /// simultaneous bursts on their own to match the reference's peak (frames 05/07), where 3–4
    /// large bursts are alive at once. This forces that overlap deliberately instead of hoping for it.
    static let clusterSizeRange: ClosedRange<Int> = 3...4
    static let clusterOffsetRange: ClosedRange<Double> = 0.1...0.3

    static let launchXFractionRange: ClosedRange<Double> = 0.1...0.9
    static let launchSpeedRange: ClosedRange<Double> = 600...900
    static let tiltMagnitudeRange: ClosedRange<Double> = 0.05...0.15
    static let burstHeightFractionRange: ClosedRange<Double> = 0.55...0.80
    /// Divides into distance/speed to get flight duration. A literal ballistic solve (constant
    /// deceleration until height is reached) isn't always solvable across the full
    /// `launchSpeedRange`×frame-height combination space — a slow rocket in a tall window would
    /// stall below its target. This empirical factor keeps duration derived from `launchSpeed`
    /// (faster rockets fly shorter) while guaranteeing every rocket reaches its exact target height.
    static let rocketAverageSpeedFactor: Double = 0.62
    static let rocketMinFlightDuration: TimeInterval = 0.35

    /// Baseline sparks per burst. Apple's reference bursts read as 800–1500 visible sparks each,
    /// with several overlapping — this baseline plus the cluster above is what gets a single frame
    /// into that range without every burst in the whole play costing that much at once.
    static let sparkCountRange: ClosedRange<Double> = 600...900
    static let burstRadiusFractionRange: ClosedRange<Double> = 0.28...0.48
    static let twoToneProbability: Double = 0.35
    /// Sparks whose sphere-sampled radial magnitude falls under this become the white inner core
    /// on two-tone bursts.
    static let coreRadiusThreshold: Double = 0.35
    static let outDecelDuration: TimeInterval = 0.35
    static let sparkGravity: Double = -80
    static let twinkleDurationRange: ClosedRange<Double> = 1.4...2.2
    static let sparkTravelVarianceRange: ClosedRange<Double> = 0.85...1.05
    /// A handful of discrete tiers rather than a continuous range: textures are cached by exact
    /// pixel size, so a continuous per-spark scale would mint a brand-new texture render for
    /// nearly every spark in a burst — synchronous CPU work heavy enough to stall a frame badly
    /// with hundreds of sparks per burst.
    static let sparkSizeTiers: [Double] = [0.75, 0.95, 1.15, 1.35]
    static let sparkBaseDiameter: CGFloat = 6

    /// Sparks near a burst's center stay compact dots; only the rim (where real shell sparks
    /// visibly streak with motion) gets elongated. Ratios are `length / width`, kept to a handful
    /// of discrete values for the same texture-cache reason as `sparkSizeTiers`.
    static let streakMidMagnitudeThreshold: Double = 0.35
    static let streakOuterMagnitudeThreshold: Double = 0.7
    static let streakLengthRatioDot: Double = 1.0
    static let streakLengthRatioMid: Double = 2.5
    static let streakLengthRatioOuter: Double = 4.0

    static let trailSpeckInterval: TimeInterval = 0.02
    static let trailSpeckLifetime: TimeInterval = 0.18
    static let trailSpeckDiameter: CGFloat = 4

    static let reduceMotionBurstCountRange: ClosedRange<Int> = 2...3
    static let reduceMotionBurstGapRange: ClosedRange<Double> = 1.8...2.6
    static let reduceMotionSparkCount = 45
    static let reduceMotionBurstRadiusFraction = 0.16
    static let reduceMotionOutDecelDuration: TimeInterval = 0.9
    static let reduceMotionGravity: Double = -20
    static let reduceMotionTwinkleDuration: TimeInterval = 2.4
    static let reduceMotionXFractionRange: ClosedRange<Double> = 0.3...0.7
    static let reduceMotionYFractionRange: ClosedRange<Double> = 0.55...0.72

    static func scaledRocketCountRange(intensity: Double) -> ClosedRange<Int> {
        let lower = max(3, Int((Double(rocketCountRange.lowerBound) * intensity).rounded()))
        let upperRaw = Int((Double(rocketCountRange.upperBound) * intensity).rounded())
        let upper = max(lower, min(14, upperRaw))
        return lower...upper
    }

    static func scaledSparkCountRange(intensity: Double) -> ClosedRange<Int> {
        let lower = max(200, Int((sparkCountRange.lowerBound * intensity).rounded()))
        let upperRaw = Int((sparkCountRange.upperBound * intensity).rounded())
        let upper = max(lower, min(2000, upperRaw))
        return lower...upper
    }
}

/// One hue family per burst, matching the reference recording's palette. Actual `NSColor` values
/// live in `FireworksEffect.swift` — this file stays SpriteKit/AppKit-free so it's testable in
/// isolation.
enum FireworksHue: CaseIterable, Sendable, Hashable {
    case tealGreen, magentaPink, gold, white, blue
}

/// A single rocket's full flight plan, generated once at spawn time so both its trajectory and
/// the burst it ends in are fixed and testable independent of frame-by-frame stepping.
struct RocketLaunch: Sendable, Equatable {
    let launchElapsed: TimeInterval
    let startXFraction: Double
    let launchSpeed: Double
    /// Horizontal drift as a fraction of frame height, signed toward center.
    let tiltFraction: Double
    let flightDuration: TimeInterval
    let burstHeightFraction: Double
    let hue: FireworksHue
    let twoTone: Bool
    let sparkCount: Int
    let burstRadius: Double
}

/// The randomized parameters for a single burst spark, generated once when its rocket bursts.
struct BurstSpark: Sendable, Equatable {
    /// Direction unit-ish vector; magnitude (`sqrt(dirX²+dirY²)`) is the sphere-sampled radial
    /// bias, already baked in so `travelDistance * dir` gives the final rest position directly.
    let dirX: Double
    let dirY: Double
    let travelDistance: Double
    let outDecelDuration: TimeInterval
    let gravity: Double
    let twinkleDuration: TimeInterval
    let twinklePhase: Double
    let sizeScale: Double
    /// `length / width` for the rendered shape. `1.0` renders as a plain round dot; anything
    /// greater renders as a petal stretched along the spark's direction of travel.
    let streakLengthRatio: Double
    let isCore: Bool
}

/// A reduce-motion burst: no rocket flight, just a gentle bloom appearing in place.
struct ReduceMotionBurst: Sendable, Equatable {
    let startElapsed: TimeInterval
    let positionXFraction: Double
    let positionYFraction: Double
    let hue: FireworksHue
}

enum FireworksSpawner {
    /// Builds the whole volley up front — 6–9 rockets (intensity-scaled) over the play window at
    /// 0.5–1.0s cadence, with a deliberate mid-volley cluster of 3–4 rockets launched moments apart
    /// so their bursts are guaranteed to overlap heavily, matching the reference's peak.
    static func makeLaunchSchedule(random: RandomSource, intensity: Double, size: CGSize) -> [RocketLaunch] {
        let count = random.int(in: FireworksParams.scaledRocketCountRange(intensity: intensity))
        let clusterSize = min(count, random.int(in: FireworksParams.clusterSizeRange))
        let soloCount = count - clusterSize
        let leadingCount = soloCount / 2
        let trailingCount = soloCount - leadingCount

        var launches: [RocketLaunch] = []
        launches.reserveCapacity(count)
        var elapsed = random.double(in: FireworksParams.firstLaunchDelayRange)

        for _ in 0..<leadingCount {
            launches.append(makeLaunch(random: random, intensity: intensity, size: size, launchElapsed: elapsed))
            elapsed += random.double(in: FireworksParams.cadenceRange)
        }

        for i in 0..<clusterSize {
            if i > 0 {
                elapsed += random.double(in: FireworksParams.clusterOffsetRange)
            }
            launches.append(makeLaunch(random: random, intensity: intensity, size: size, launchElapsed: elapsed))
        }
        if clusterSize > 0 {
            elapsed += random.double(in: FireworksParams.cadenceRange)
        }

        for _ in 0..<trailingCount {
            launches.append(makeLaunch(random: random, intensity: intensity, size: size, launchElapsed: elapsed))
            elapsed += random.double(in: FireworksParams.cadenceRange)
        }

        return launches
    }

    private static func makeLaunch(random: RandomSource, intensity: Double, size: CGSize, launchElapsed: TimeInterval) -> RocketLaunch {
        let startXFraction = random.double(in: FireworksParams.launchXFractionRange)
        let launchSpeed = random.double(in: FireworksParams.launchSpeedRange)
        let tiltSign: Double = startXFraction < 0.5 ? 1 : -1
        let tiltFraction = tiltSign * random.double(in: FireworksParams.tiltMagnitudeRange)
        let burstHeightFraction = random.double(in: FireworksParams.burstHeightFractionRange)
        let burstHeightPoints = burstHeightFraction * Double(size.height)
        let flightDuration = RocketMotion.flightDuration(launchSpeed: launchSpeed, burstHeightPoints: burstHeightPoints)
        let hue = random.pick(FireworksHue.allCases) ?? .white
        let twoTone = random.bool(probability: FireworksParams.twoToneProbability)
        let sparkCount = random.int(in: FireworksParams.scaledSparkCountRange(intensity: intensity))
        let burstRadius = random.double(in: FireworksParams.burstRadiusFractionRange) * Double(size.height)

        return RocketLaunch(
            launchElapsed: launchElapsed,
            startXFraction: startXFraction,
            launchSpeed: launchSpeed,
            tiltFraction: tiltFraction,
            flightDuration: flightDuration,
            burstHeightFraction: burstHeightFraction,
            hue: hue,
            twoTone: twoTone,
            sparkCount: sparkCount,
            burstRadius: burstRadius
        )
    }

    /// Draws `count` sparks by sampling uniform points on a sphere and projecting to 2D — the
    /// foreshortening naturally clusters points near the rim, matching a real shell burst's dense
    /// edge, without hand-tuning a radial density curve.
    static func makeBurstSparks(
        random: RandomSource,
        count: Int,
        burstRadius: Double,
        twoTone: Bool,
        outDecelDuration: TimeInterval = FireworksParams.outDecelDuration,
        gravity: Double = FireworksParams.sparkGravity,
        twinkleDurationRange: ClosedRange<Double> = FireworksParams.twinkleDurationRange
    ) -> [BurstSpark] {
        (0..<count).map { _ in
            let cosPhi = random.double(in: -1...1)
            let sinPhi = (1 - cosPhi * cosPhi).squareRoot()
            let theta = random.double(in: 0...(2 * .pi))
            let dirX = sinPhi * cos(theta)
            let dirY = sinPhi * sin(theta)

            let travelDistance = burstRadius * random.double(in: FireworksParams.sparkTravelVarianceRange)
            let twinkleDuration = random.double(in: twinkleDurationRange)
            let twinklePhase = random.double(in: 0...(2 * .pi))
            let sizeScale = random.pick(FireworksParams.sparkSizeTiers) ?? 1.0
            let isCore = twoTone && sinPhi < FireworksParams.coreRadiusThreshold

            let streakLengthRatio: Double
            if sinPhi < FireworksParams.streakMidMagnitudeThreshold {
                streakLengthRatio = FireworksParams.streakLengthRatioDot
            } else if sinPhi < FireworksParams.streakOuterMagnitudeThreshold {
                streakLengthRatio = FireworksParams.streakLengthRatioMid
            } else {
                streakLengthRatio = FireworksParams.streakLengthRatioOuter
            }

            return BurstSpark(
                dirX: dirX,
                dirY: dirY,
                travelDistance: travelDistance,
                outDecelDuration: outDecelDuration,
                gravity: gravity,
                twinkleDuration: twinkleDuration,
                twinklePhase: twinklePhase,
                sizeScale: sizeScale,
                streakLengthRatio: streakLengthRatio,
                isCore: isCore
            )
        }
    }

    /// 2–3 gentle bursts staggered across the play, for reduce-motion — no rockets, just bloom
    /// and fade in place.
    static func makeReduceMotionSchedule(random: RandomSource, size: CGSize) -> [ReduceMotionBurst] {
        let count = random.int(in: FireworksParams.reduceMotionBurstCountRange)
        var elapsed: TimeInterval = 0
        var bursts: [ReduceMotionBurst] = []
        bursts.reserveCapacity(count)
        for _ in 0..<count {
            let xFraction = random.double(in: FireworksParams.reduceMotionXFractionRange)
            let yFraction = random.double(in: FireworksParams.reduceMotionYFractionRange)
            let hue = random.pick(FireworksHue.allCases) ?? .white
            bursts.append(ReduceMotionBurst(startElapsed: elapsed, positionXFraction: xFraction, positionYFraction: yFraction, hue: hue))
            elapsed += random.double(in: FireworksParams.reduceMotionBurstGapRange)
        }
        return bursts
    }
}

/// Pure per-frame motion for a climbing rocket. Position eases from launch to burst height with
/// `easeOutCubic` — fast off the pad, slowing as it climbs — which reads as a decelerating rocket
/// without needing a literal ballistic solve (see `rocketAverageSpeedFactor`'s doc comment for why
/// a real kinematic solve isn't reliable across the full speed/frame-height combination space).
enum RocketMotion {
    static func flightDuration(launchSpeed: Double, burstHeightPoints: Double) -> TimeInterval {
        guard launchSpeed > 0 else { return FireworksParams.rocketMinFlightDuration }
        let duration = burstHeightPoints / (launchSpeed * FireworksParams.rocketAverageSpeedFactor)
        return max(duration, FireworksParams.rocketMinFlightDuration)
    }

    static func position(elapsed: TimeInterval, launch: RocketLaunch, size: CGSize) -> CGPoint {
        let clampedElapsed = min(max(elapsed, 0), launch.flightDuration)
        let progress = launch.flightDuration > 0 ? clampedElapsed / launch.flightDuration : 1
        let eased = Easing.easeOutCubic(progress)
        let y = launch.burstHeightFraction * Double(size.height) * eased
        let x = launch.startXFraction * Double(size.width) + launch.tiltFraction * Double(size.height) * progress
        return CGPoint(x: x, y: y)
    }
}

/// Pure per-frame motion for a single burst spark, relative to its burst's fixed center.
enum SparkMotion {
    /// Sparks decelerate outward to their sampled travel distance, then droop under gravity for
    /// the rest of their life — the outward motion and the fall aren't mutually exclusive, they
    /// overlap exactly like a real shell's sparks.
    static func offset(elapsed: TimeInterval, spark: BurstSpark) -> CGPoint {
        let outProgress = min(max(elapsed / max(spark.outDecelDuration, 0.0001), 0), 1)
        let radius = spark.travelDistance * Easing.easeOutCubic(outProgress)
        let dx = spark.dirX * radius
        let dyOutward = spark.dirY * radius
        let dyGravity = 0.5 * spark.gravity * elapsed * elapsed
        return CGPoint(x: dx, y: dyOutward + dyGravity)
    }

    /// Instantaneous velocity — the derivative of `offset(elapsed:spark:)` — used to orient
    /// elongated streak sparks along their actual direction of travel rather than their fixed
    /// launch direction, so a spark past its outward-decel window visibly points into its fall.
    static func velocity(elapsed: TimeInterval, spark: BurstSpark) -> CGPoint {
        let outDecel = max(spark.outDecelDuration, 0.0001)
        let u = min(max(elapsed / outDecel, 0), 1)
        // d/dt[travelDistance · easeOutCubic(t/outDecel)] — zero once outward motion has settled.
        let outwardRate = elapsed < outDecel ? spark.travelDistance * 3 * (1 - u) * (1 - u) / outDecel : 0
        let vx = spark.dirX * outwardRate
        let vy = spark.dirY * outwardRate + spark.gravity * elapsed
        return CGPoint(x: vx, y: vy)
    }

    /// Holds at full brightness for the first ~45% of a spark's life, then fades — reads as a
    /// bright flash that lingers and dies rather than a continuous dim-from-birth fade, matching
    /// the reference's saturated look. The flicker term still varies alpha within the hold and
    /// fade windows so sparks sparkle instead of holding a flat plateau; its floor stays high
    /// enough that sparks never read as dim.
    static func alpha(elapsed: TimeInterval, spark: BurstSpark) -> Double {
        guard spark.twinkleDuration > 0, elapsed < spark.twinkleDuration else { return 0 }
        let progress = elapsed / spark.twinkleDuration
        let holdFraction = 0.45
        let envelope: Double
        if progress < holdFraction {
            envelope = 1
        } else {
            let fadeProgress = (progress - holdFraction) / (1 - holdFraction)
            envelope = 1 - Easing.smoothstep(fadeProgress)
        }
        let flicker = 0.78 + 0.22 * sin(progress * 46 + spark.twinklePhase)
        return max(0, envelope * flicker)
    }
}
