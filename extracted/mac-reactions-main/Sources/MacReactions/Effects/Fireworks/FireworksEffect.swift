import SpriteKit

/// FaceTime-style fireworks: a volley of rockets climbs from the bottom edge, each bursting into
/// a one-hue-family spark sphere. Everything — launch schedule, trajectories, spark directions,
/// hue/burst-size choices — is driven by the seeded functions in `FireworksSimulation.swift`, so
/// the deterministic parts of a play are reproducible under a fixed seed even though rockets and
/// sparks are custom `SKSpriteNode`s (not `SKEmitterNode`s) for full per-particle control over
/// the decelerate-then-droop-then-twinkle motion the reference recording shows.
@MainActor
public final class FireworksEffect: ReactionEffect {
    public static let defaultDuration: TimeInterval = 7

    private struct LiveRocket {
        let node: SKSpriteNode
        let launch: RocketLaunch
        var trailAccumulator: TimeInterval = 0
    }

    private struct LiveSpark {
        let node: SKSpriteNode
        let spark: BurstSpark
        let basePosition: CGPoint
        let burstElapsed: TimeInterval
    }

    private struct LiveTrailSpeck {
        let node: SKSpriteNode
        let spawnElapsed: TimeInterval
    }

    private static let hueColors: [FireworksHue: NSColor] = [
        .tealGreen: NSColor(srgbRed: 0.15, green: 0.98, blue: 0.65, alpha: 1),
        .magentaPink: NSColor(srgbRed: 1.0, green: 0.15, blue: 0.75, alpha: 1),
        .gold: NSColor(srgbRed: 1.0, green: 0.75, blue: 0.15, alpha: 1),
        .white: NSColor(srgbRed: 1.0, green: 0.98, blue: 0.94, alpha: 1),
        .blue: NSColor(srgbRed: 0.25, green: 0.55, blue: 1.0, alpha: 1),
    ]

    private var container: SKNode?
    private var size: CGSize = .zero
    private var reactionContext: ReactionContext?

    private var rocketPool: NodePool?
    private var sparkPool: NodePool?
    private var trailPool: NodePool?

    private var schedule: [RocketLaunch] = []
    private var nextLaunchIndex = 0
    private var reduceMotionSchedule: [ReduceMotionBurst] = []
    private var nextReduceMotionIndex = 0

    private var liveRockets: [LiveRocket] = []
    private var liveSparks: [LiveSpark] = []
    private var liveTrailSpecks: [LiveTrailSpeck] = []

    private var isReduceMotion = false
    private var isWindingDown = false

    public init() {}

    public func begin(in container: SKNode, size: CGSize, context: ReactionContext) {
        self.container = container
        self.size = size
        self.reactionContext = context
        self.isReduceMotion = context.reduceMotion

        let rocketPool = NodePool { SKSpriteNode() }
        let sparkPool = NodePool { SKSpriteNode() }
        let trailPool = NodePool { SKSpriteNode() }
        rocketPool.preWarm(count: 4)
        // A guaranteed mid-volley cluster (see FireworksParams.clusterSizeRange) can put several
        // hundred-spark bursts alive at once — pre-warm generously so that peak doesn't stall on
        // node allocation.
        sparkPool.preWarm(count: 3000)
        trailPool.preWarm(count: 40)
        self.rocketPool = rocketPool
        self.sparkPool = sparkPool
        self.trailPool = trailPool

        if context.reduceMotion {
            reduceMotionSchedule = FireworksSpawner.makeReduceMotionSchedule(random: context.random, size: size)
        } else {
            schedule = FireworksSpawner.makeLaunchSchedule(random: context.random, intensity: context.intensity, size: size)
        }
    }

    public func update(deltaTime: TimeInterval, elapsed: TimeInterval) {
        guard let context = reactionContext else { return }

        if isReduceMotion {
            updateReduceMotionBursts(elapsed: elapsed, context: context)
        } else {
            updateRockets(deltaTime: deltaTime, elapsed: elapsed, context: context)
            updateTrailSpecks(elapsed: elapsed)
        }
        updateSparks(elapsed: elapsed)

        if isWindingDown, liveRockets.isEmpty, liveSparks.isEmpty, liveTrailSpecks.isEmpty {
            context.finish()
        }
    }

    public func windDown() {
        guard !isWindingDown else { return }
        isWindingDown = true
        // Cuts off anything not yet launched; rockets and sparks already in flight still finish
        // naturally through update(_:) below.
        nextLaunchIndex = schedule.count
        nextReduceMotionIndex = reduceMotionSchedule.count
        if liveRockets.isEmpty, liveSparks.isEmpty, liveTrailSpecks.isEmpty {
            reactionContext?.finish()
        }
    }

    // MARK: - Standard volley

    private func updateRockets(deltaTime: TimeInterval, elapsed: TimeInterval, context: ReactionContext) {
        if !isWindingDown {
            while nextLaunchIndex < schedule.count, schedule[nextLaunchIndex].launchElapsed <= elapsed {
                launchRocket(schedule[nextLaunchIndex], context: context)
                nextLaunchIndex += 1
            }
        }

        guard let rocketPool, let trailPool, let container else { return }

        var stillFlying: [LiveRocket] = []
        stillFlying.reserveCapacity(liveRockets.count)
        for rocket in liveRockets {
            var rocket = rocket
            let rocketElapsed = elapsed - rocket.launch.launchElapsed

            if rocketElapsed >= rocket.launch.flightDuration {
                let burstPosition = RocketMotion.position(elapsed: rocket.launch.flightDuration, launch: rocket.launch, size: size)
                rocketPool.release(rocket.node)
                spawnBurst(
                    hue: rocket.launch.hue,
                    twoTone: rocket.launch.twoTone,
                    sparkCount: rocket.launch.sparkCount,
                    burstRadius: rocket.launch.burstRadius,
                    position: burstPosition,
                    elapsed: elapsed,
                    context: context,
                    gentle: false
                )
                continue
            }

            let position = RocketMotion.position(elapsed: rocketElapsed, launch: rocket.launch, size: size)
            rocket.node.position = position

            rocket.trailAccumulator += deltaTime
            while rocket.trailAccumulator >= FireworksParams.trailSpeckInterval {
                rocket.trailAccumulator -= FireworksParams.trailSpeckInterval
                spawnTrailSpeck(at: position, hue: rocket.launch.hue, context: context, trailPool: trailPool, container: container, elapsed: elapsed)
            }

            stillFlying.append(rocket)
        }
        liveRockets = stillFlying
    }

    private func launchRocket(_ launch: RocketLaunch, context: ReactionContext) {
        guard let rocketPool, let container else { return }
        let node = rocketPool.acquire()
        let diameter: CGFloat = 10
        node.texture = context.textures.radialGlow(diameter: diameter, color: Self.hueColors[.white]!)
        node.size = CGSize(width: diameter, height: diameter)
        node.alpha = 1
        node.blendMode = .add
        node.zPosition = 3
        node.removeFromParent()
        container.addChild(node)
        node.position = RocketMotion.position(elapsed: 0, launch: launch, size: size)

        liveRockets.append(LiveRocket(node: node, launch: launch))
    }

    private func spawnTrailSpeck(
        at position: CGPoint,
        hue: FireworksHue,
        context: ReactionContext,
        trailPool: NodePool,
        container: SKNode,
        elapsed: TimeInterval
    ) {
        let node = trailPool.acquire()
        let diameter = FireworksParams.trailSpeckDiameter
        let color = (Self.hueColors[hue] ?? Self.hueColors[.white]!).withAlphaComponent(0.7)
        node.texture = context.textures.radialGlow(diameter: diameter, color: color)
        node.size = CGSize(width: diameter, height: diameter)
        node.alpha = 0.7
        node.blendMode = .add
        node.zPosition = 1
        node.removeFromParent()
        container.addChild(node)
        node.position = position

        liveTrailSpecks.append(LiveTrailSpeck(node: node, spawnElapsed: elapsed))
    }

    private func updateTrailSpecks(elapsed: TimeInterval) {
        guard let trailPool else { return }
        var stillLive: [LiveTrailSpeck] = []
        stillLive.reserveCapacity(liveTrailSpecks.count)
        for speck in liveTrailSpecks {
            let progress = (elapsed - speck.spawnElapsed) / FireworksParams.trailSpeckLifetime
            if progress >= 1 {
                trailPool.release(speck.node)
                continue
            }
            speck.node.alpha = 0.7 * (1 - progress)
            stillLive.append(speck)
        }
        liveTrailSpecks = stillLive
    }

    // MARK: - Reduce motion

    private func updateReduceMotionBursts(elapsed: TimeInterval, context: ReactionContext) {
        guard !isWindingDown else { return }
        while nextReduceMotionIndex < reduceMotionSchedule.count, reduceMotionSchedule[nextReduceMotionIndex].startElapsed <= elapsed {
            let burst = reduceMotionSchedule[nextReduceMotionIndex]
            let position = CGPoint(x: burst.positionXFraction * size.width, y: burst.positionYFraction * size.height)
            spawnBurst(
                hue: burst.hue,
                twoTone: false,
                sparkCount: FireworksParams.reduceMotionSparkCount,
                burstRadius: FireworksParams.reduceMotionBurstRadiusFraction * Double(size.height),
                position: position,
                elapsed: elapsed,
                context: context,
                gentle: true
            )
            nextReduceMotionIndex += 1
        }
    }

    // MARK: - Bursts (shared by both paths)

    private func spawnBurst(
        hue: FireworksHue,
        twoTone: Bool,
        sparkCount: Int,
        burstRadius: Double,
        position: CGPoint,
        elapsed: TimeInterval,
        context: ReactionContext,
        gentle: Bool
    ) {
        guard let sparkPool, let container else { return }

        let sparks = gentle
            ? FireworksSpawner.makeBurstSparks(
                random: context.random,
                count: sparkCount,
                burstRadius: burstRadius,
                twoTone: twoTone,
                outDecelDuration: FireworksParams.reduceMotionOutDecelDuration,
                gravity: FireworksParams.reduceMotionGravity,
                twinkleDurationRange: FireworksParams.reduceMotionTwinkleDuration...FireworksParams.reduceMotionTwinkleDuration
            )
            : FireworksSpawner.makeBurstSparks(random: context.random, count: sparkCount, burstRadius: burstRadius, twoTone: twoTone)

        for spark in sparks {
            let node = sparkPool.acquire()
            let width = FireworksParams.sparkBaseDiameter * CGFloat(spark.sizeScale)
            let color = spark.isCore ? Self.hueColors[.white]! : (Self.hueColors[hue] ?? Self.hueColors[.white]!)

            if spark.streakLengthRatio > 1.0 {
                let length = width * CGFloat(spark.streakLengthRatio)
                let colorKey = spark.isCore ? "core" : "\(hue)"
                node.texture = petalTexture(context: context, width: width, length: length, colorKey: colorKey, color: color)
                node.size = CGSize(width: width, height: length)
            } else {
                node.texture = context.textures.radialGlow(diameter: width, color: color)
                node.size = CGSize(width: width, height: width)
            }
            node.alpha = 1
            node.zRotation = 0
            node.blendMode = .add
            node.zPosition = 2
            node.removeFromParent()
            container.addChild(node)
            node.position = position

            liveSparks.append(LiveSpark(node: node, spark: spark, basePosition: position, burstElapsed: elapsed))
        }
    }

    /// An elongated soft-edged glow — a circular radial gradient drawn into a horizontally
    /// squashed context so it reads as a petal stretched along the texture's vertical axis.
    /// Rim sparks get rotated to point this axis along their direction of travel (see
    /// `updateSparks`), giving the reference's streaked-rim look instead of uniform round dots.
    private func petalTexture(context: ReactionContext, width: CGFloat, length: CGFloat, colorKey: String, color: NSColor) -> SKTexture {
        let key = "fireworks-petal-w\(width)-l\(length)-\(colorKey)"
        return context.textures.texture(key: key, size: CGSize(width: width, height: length)) { cgContext, size in
            cgContext.saveGState()
            cgContext.translateBy(x: size.width / 2, y: size.height / 2)
            let squash = size.width / size.height
            cgContext.scaleBy(x: squash, y: 1)
            let colors = [color.withAlphaComponent(1.0).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cgContext.drawRadialGradient(
                    gradient,
                    startCenter: .zero, startRadius: 0,
                    endCenter: .zero, endRadius: size.height / 2,
                    options: []
                )
            }
            cgContext.restoreGState()
        }
    }

    private func updateSparks(elapsed: TimeInterval) {
        guard let sparkPool else { return }
        var stillLive: [LiveSpark] = []
        stillLive.reserveCapacity(liveSparks.count)
        for spark in liveSparks {
            let sparkElapsed = elapsed - spark.burstElapsed
            let alpha = SparkMotion.alpha(elapsed: sparkElapsed, spark: spark.spark)
            if alpha <= 0.001 {
                sparkPool.release(spark.node)
                continue
            }
            let offset = SparkMotion.offset(elapsed: sparkElapsed, spark: spark.spark)
            spark.node.position = CGPoint(x: spark.basePosition.x + offset.x, y: spark.basePosition.y + offset.y)
            spark.node.alpha = alpha
            if spark.spark.streakLengthRatio > 1.0 {
                let velocity = SparkMotion.velocity(elapsed: sparkElapsed, spark: spark.spark)
                if velocity.x != 0 || velocity.y != 0 {
                    spark.node.zRotation = atan2(velocity.y, velocity.x) - .pi / 2
                }
            }
            stillLive.append(spark)
        }
        liveSparks = stillLive
    }
}
