import SpriteKit

/// FaceTime-style rain: thin grey streaks falling fast at a slight consistent lean,
/// clustered into a handful of drifting vertical "curtain" bands rather than spread uniformly,
/// with a subtle full-frame dim that breathes in and out with the effect.
///
/// Streaks are custom-animated `SKSpriteNode`s from a `NodePool`, not `SKEmitterNode` — banding
/// needs the spawn X biased into seeded curtain positions and the bottom fade needs to key off
/// absolute frame position, neither of which an emitter's built-in parameters express. The pure
/// math (band drift, spawn bias, envelope, fade) lives in `RainSimulation.swift` so it's testable
/// without SpriteKit.
@MainActor
public final class RainEffect: ReactionEffect {
    public static let defaultDuration: TimeInterval = 5

    private struct LiveStreak {
        let node: SKSpriteNode
        let velocity: CGVector
        let baseOpacity: Double
    }

    private var container: SKNode?
    private var size: CGSize = .zero
    private var pool: NodePool?
    private var live: [LiveStreak] = []
    private var bands: [RainBand] = []
    private var spawnAccumulator: [RainLayer: Double] = [:]
    private var angleDegrees: Double = 0
    private var leanSign: Double = 1
    private var reduceMotion = false
    private var isSpawning = false
    private var isWindingDown = false
    /// Absolute `elapsed` at the moment `windDown()` was called — captured on the following
    /// `update()` (which has the authoritative value) since `windDown()` itself isn't given one.
    private var windDownElapsed: TimeInterval?
    private var dimNode: SKSpriteNode?
    private var reactionContext: ReactionContext?

    public init() {}

    public func begin(in container: SKNode, size: CGSize, context: ReactionContext) {
        self.container = container
        self.size = size
        self.reactionContext = context
        self.reduceMotion = context.reduceMotion

        let pool = NodePool { SKSpriteNode() }
        pool.preWarm(count: 420)
        self.pool = pool

        angleDegrees = context.random.double(in: RainParams.angleDegreesRange)
        leanSign = context.random.bool() ? 1 : -1
        bands = RainBandLayout.makeBands(random: context.random, sceneWidth: Double(size.width))
        spawnAccumulator = Dictionary(uniqueKeysWithValues: RainLayer.allCases.map { ($0, 0) })
        isSpawning = true

        if !context.reduceMotion {
            let dim = SKSpriteNode(color: .black, size: size)
            dim.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            dim.position = CGPoint(x: size.width / 2, y: size.height / 2)
            dim.alpha = 0
            dim.zPosition = 10
            container.addChild(dim)
            dimNode = dim
        }
    }

    public func update(deltaTime: TimeInterval, elapsed: TimeInterval) {
        guard let context = reactionContext, let container else { return }

        if isWindingDown, windDownElapsed == nil {
            windDownElapsed = elapsed
        }

        bands = bands.map { $0.advanced(by: deltaTime, sceneWidth: Double(size.width)) }

        if isSpawning {
            let rateScale = context.intensity * (reduceMotion ? RainParams.reduceMotionRateScale : 1)
            let envelope = RainMotion.birthRateMultiplier(elapsed: elapsed)
            for layer in RainLayer.allCases {
                let rate = layer.baseBirthRate * rateScale * envelope
                var accumulated = (spawnAccumulator[layer] ?? 0) + rate * deltaTime
                while accumulated >= 1 {
                    accumulated -= 1
                    spawnStreak(layer: layer, context: context, container: container)
                }
                spawnAccumulator[layer] = accumulated
            }
        }

        var stillLive: [LiveStreak] = []
        stillLive.reserveCapacity(live.count)
        for streak in live {
            streak.node.position.x += CGFloat(streak.velocity.dx * deltaTime)
            streak.node.position.y += CGFloat(streak.velocity.dy * deltaTime)

            let yFraction = Double(streak.node.position.y / max(size.height, 1))
            let fade = RainMotion.bottomFadeAlpha(yFraction: yFraction)
            streak.node.alpha = streak.baseOpacity * fade

            if fade <= 0.001 {
                pool?.release(streak.node)
                continue
            }
            stillLive.append(streak)
        }
        live = stillLive

        if let dimNode {
            let alpha = RainMotion.dimAlpha(elapsed: elapsed, windDownElapsed: windDownElapsed)
            dimNode.alpha = alpha
            if windDownElapsed != nil, alpha <= 0.001 {
                dimNode.removeFromParent()
                self.dimNode = nil
            }
        }

        checkFinish()
    }

    public func windDown() {
        guard !isWindingDown else { return }
        isWindingDown = true
        isSpawning = false
        checkFinish()
    }

    private func checkFinish() {
        guard isWindingDown, live.isEmpty, dimNode == nil else { return }
        reactionContext?.finish()
    }

    private func spawnStreak(layer: RainLayer, context: ReactionContext, container: SKNode) {
        let spawn = RainSpawner.makeStreak(layer: layer, random: context.random, bands: bands, sceneWidth: Double(size.width))
        let speed = reduceMotion ? spawn.speed * RainParams.reduceMotionSpeedScale : spawn.speed
        let velocity = RainMotion.velocity(speed: speed, angleDegrees: angleDegrees, leanSign: leanSign)

        let node = pool?.acquire() ?? SKSpriteNode()
        node.texture = Self.streakTexture(for: layer, context: context)
        node.size = CGSize(width: spawn.width, height: spawn.length)
        node.zRotation = RainMotion.rotation(for: velocity)
        node.zPosition = layer.zPosition
        node.alpha = spawn.opacity
        node.removeFromParent()
        container.addChild(node)
        node.position = CGPoint(x: CGFloat(spawn.startX), y: size.height + spawn.length)

        live.append(LiveStreak(node: node, velocity: velocity, baseOpacity: spawn.opacity))
    }

    /// One texture per layer, shared by every streak in it — `node.size` stretches the gradient
    /// to each streak's randomized length/width, which reads fine since it's a plain linear ramp.
    private static func streakTexture(for layer: RainLayer, context: ReactionContext) -> SKTexture {
        let nativeSize = CGSize(width: 12, height: 96)
        return context.textures.texture(key: "rain-streak-\(layer.textureKey)", size: nativeSize) { cgContext, size in
            // Mid-grey rather than near-white: alpha-blended over a light wall it reads as a
            // darkening streak, over a dark one as a lightening streak — matching how the
            // reference clip's water reads against either kind of backdrop.
            let colors = [
                NSColor(white: 0.55, alpha: 0).cgColor,
                NSColor(white: 0.55, alpha: 1).cgColor
            ] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else {
                return
            }
            // Trailing (tail) end is transparent, leading (tip) end is opaque — `RainMotion.rotation`
            // aligns this local +y axis with the fall direction so the tip leads.
            cgContext.drawLinearGradient(
                gradient,
                start: CGPoint(x: size.width / 2, y: 0),
                end: CGPoint(x: size.width / 2, y: size.height),
                options: []
            )
        }
    }
}
