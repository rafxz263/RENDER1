import SpriteKit

/// FaceTime-style hearts: staggered flat neon-red hearts drifting up from the lower third with a
/// sine wobble, drawn from a hand-built Core Graphics path (not the ❤️ glyph — the reference
/// hearts are a uniform hot red-coral with a strong soft outer bloom, not the glyph's flat-icon
/// look). Motion math lives in `HeartsSimulation.swift` so it's testable independent of SpriteKit.
@MainActor
public final class HeartsEffect: ReactionEffect {
    public static let defaultDuration: TimeInterval = 4.5

    private struct LiveHeart {
        let heartNode: SKSpriteNode
        let glowNode: SKSpriteNode
        let spawn: HeartSpawn
        let spawnElapsed: TimeInterval
        let baseX: CGFloat
        let spawnY: CGFloat
    }

    private struct ReduceMotionHeart {
        let heartNode: SKSpriteNode
        let glowNode: SKSpriteNode
        let spawnElapsed: TimeInterval
    }

    /// Uniform hot neon red-coral fill (the reference has no dark rim or white specular dot — it's
    /// flat, with only faint internal shading), plus the tint used for the surrounding glow.
    private static let baseColor = NSColor(srgbRed: 1.0, green: 0.22, blue: 0.29, alpha: 1)
    private static let lightWashColor = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.46, alpha: 1)
    private static let darkWashColor = NSColor(srgbRed: 0.72, green: 0.05, blue: 0.13, alpha: 1)
    private static let glowColor = NSColor(srgbRed: 1.0, green: 0.18, blue: 0.24, alpha: 1)

    private var container: SKNode?
    private var size: CGSize = .zero
    private var heartPool: NodePool?
    private var glowPool: NodePool?
    private var pendingSpawns: [HeartSpawn] = []
    private var live: [LiveHeart] = []
    private var reduceMotionHearts: [ReduceMotionHeart] = []
    private var isSpawning = false
    private var isWindingDown = false
    private var isReduceMotion = false
    private var reactionContext: ReactionContext?

    public init() {}

    public func begin(in container: SKNode, size: CGSize, context: ReactionContext) {
        self.container = container
        self.size = size
        self.reactionContext = context
        self.isReduceMotion = context.reduceMotion

        let heartPool = NodePool { SKSpriteNode() }
        let glowPool = NodePool { SKSpriteNode() }
        heartPool.preWarm(count: 12)
        glowPool.preWarm(count: 12)
        self.heartPool = heartPool
        self.glowPool = glowPool

        if context.reduceMotion {
            for index in 0..<HeartsParams.reduceMotionHeartCount {
                let spawn = HeartsSpawner.makeReduceMotionHeart(index: index, random: context.random)
                spawnReduceMotionHeart(spawn, context: context)
            }
        } else {
            let count = HeartsParams.heartCount(intensity: context.intensity)
            pendingSpawns = (0..<count).map { HeartsSpawner.makeHeart(index: $0, random: context.random) }
            isSpawning = true
        }
    }

    public func update(deltaTime: TimeInterval, elapsed: TimeInterval) {
        guard let context = reactionContext else { return }

        if isReduceMotion {
            updateReduceMotion(elapsed: elapsed)
            return
        }

        if isSpawning {
            var stillPending: [HeartSpawn] = []
            stillPending.reserveCapacity(pendingSpawns.count)
            for spawn in pendingSpawns {
                if elapsed >= spawn.spawnDelay {
                    spawnHeart(spawn, elapsed: elapsed, context: context)
                } else {
                    stillPending.append(spawn)
                }
            }
            pendingSpawns = stillPending
            if pendingSpawns.isEmpty {
                isSpawning = false
            }
        }

        var stillLive: [LiveHeart] = []
        stillLive.reserveCapacity(live.count)
        for heart in live {
            let age = elapsed - heart.spawnElapsed
            let riseSpeed = heart.spawn.riseSpeedFraction * Double(size.height)
            let currentY = HeartsMotion.positionY(spawnY: heart.spawnY, riseSpeed: riseSpeed, ageSinceSpawn: age)
            let currentYFraction = size.height > 0 ? Double(currentY / size.height) : 1
            let heightProgress = HeartsMotion.heightProgress(spawnYFraction: heart.spawn.yFraction, currentYFraction: currentYFraction)
            let alpha = HeartsMotion.fadeAlpha(heightFraction: currentYFraction)

            if heightProgress >= 1 || alpha <= 0.001 {
                heartPool?.release(heart.heartNode)
                glowPool?.release(heart.glowNode)
                continue
            }

            let wobble = HeartsMotion.wobbleOffset(ageSinceSpawn: age, frequency: heart.spawn.wobbleFrequency, phase: heart.spawn.wobblePhase)
            let tilt = HeartsMotion.tilt(ageSinceSpawn: age, frequency: heart.spawn.wobbleFrequency, phase: heart.spawn.wobblePhase)
            let scale = CGFloat(HeartsMotion.scale(ageSinceSpawn: age, heightProgress: heightProgress))

            let position = CGPoint(x: heart.baseX + wobble, y: currentY)
            heart.heartNode.position = position
            heart.heartNode.zRotation = tilt
            heart.heartNode.setScale(scale)
            heart.heartNode.alpha = CGFloat(alpha)

            heart.glowNode.position = position
            heart.glowNode.setScale(scale)
            heart.glowNode.alpha = CGFloat(alpha) * 0.9

            stillLive.append(heart)
        }
        live = stillLive

        if isWindingDown, !isSpawning, live.isEmpty {
            context.finish()
        }
    }

    public func windDown() {
        guard !isWindingDown else { return }
        isWindingDown = true

        // Standard motion: drop any hearts that haven't spawned yet, let airborne ones finish
        // their rise/fade naturally in `update`. Reduce motion: each heart is already on its own
        // timed fade cycle, so there's nothing extra to stop.
        if !isReduceMotion {
            isSpawning = false
            pendingSpawns.removeAll()
        }

        if live.isEmpty, reduceMotionHearts.isEmpty {
            reactionContext?.finish()
        }
    }

    private func updateReduceMotion(elapsed: TimeInterval) {
        guard let context = reactionContext else { return }

        var stillActive: [ReduceMotionHeart] = []
        stillActive.reserveCapacity(reduceMotionHearts.count)
        for heart in reduceMotionHearts {
            let age = elapsed - heart.spawnElapsed
            if age >= HeartsParams.reduceMotionCycleDuration {
                heartPool?.release(heart.heartNode)
                glowPool?.release(heart.glowNode)
                continue
            }
            let alpha = CGFloat(HeartsMotion.reduceMotionAlpha(ageSinceSpawn: age))
            heart.heartNode.alpha = alpha
            heart.glowNode.alpha = alpha * 0.9
            stillActive.append(heart)
        }
        reduceMotionHearts = stillActive

        if isWindingDown, reduceMotionHearts.isEmpty {
            context.finish()
        }
    }

    private func spawnHeart(_ spawn: HeartSpawn, elapsed: TimeInterval, context: ReactionContext) {
        guard let container, let heartPool, let glowPool else { return }

        let heartNode = heartPool.acquire()
        let glowNode = glowPool.acquire()

        let texture = Self.heartTexture(textures: context.textures, pointSize: spawn.size)
        heartNode.texture = texture
        heartNode.size = texture.size()
        heartNode.zPosition = 2
        heartNode.zRotation = 0
        heartNode.alpha = 1
        heartNode.removeFromParent()

        // Reference hearts have no rim/specular — the "3D puffy" read comes from a strong soft
        // outer bloom instead, so this glow is sized and lit well past what the flat fill alone
        // would suggest.
        let glowDiameter = spawn.size * 2.6
        glowNode.texture = context.textures.radialGlow(diameter: glowDiameter, color: Self.glowColor)
        glowNode.size = CGSize(width: glowDiameter, height: glowDiameter)
        glowNode.zPosition = 1
        glowNode.zRotation = 0
        glowNode.alpha = 0.85
        glowNode.removeFromParent()

        container.addChild(glowNode)
        container.addChild(heartNode)

        let baseX = CGFloat(spawn.xFraction) * size.width
        let spawnY = CGFloat(spawn.yFraction) * size.height
        let position = CGPoint(x: baseX, y: spawnY)
        heartNode.position = position
        heartNode.setScale(CGFloat(HeartsParams.popInStartScale))
        glowNode.position = position
        glowNode.setScale(CGFloat(HeartsParams.popInStartScale))

        live.append(LiveHeart(heartNode: heartNode, glowNode: glowNode, spawn: spawn, spawnElapsed: elapsed, baseX: baseX, spawnY: spawnY))
    }

    private func spawnReduceMotionHeart(_ spawn: ReduceMotionHeartSpawn, context: ReactionContext) {
        guard let container, let heartPool, let glowPool else { return }

        let heartNode = heartPool.acquire()
        let glowNode = glowPool.acquire()

        let texture = Self.heartTexture(textures: context.textures, pointSize: spawn.size)
        heartNode.texture = texture
        heartNode.size = texture.size()
        heartNode.zPosition = 2
        heartNode.zRotation = 0
        heartNode.setScale(1)
        heartNode.alpha = 0
        heartNode.removeFromParent()

        let glowDiameter = spawn.size * 2.6
        glowNode.texture = context.textures.radialGlow(diameter: glowDiameter, color: Self.glowColor)
        glowNode.size = CGSize(width: glowDiameter, height: glowDiameter)
        glowNode.zPosition = 1
        glowNode.zRotation = 0
        glowNode.setScale(1)
        glowNode.alpha = 0
        glowNode.removeFromParent()

        container.addChild(glowNode)
        container.addChild(heartNode)

        let position = CGPoint(x: CGFloat(spawn.xFraction) * size.width, y: CGFloat(spawn.yFraction) * size.height)
        heartNode.position = position
        glowNode.position = position

        reduceMotionHearts.append(ReduceMotionHeart(heartNode: heartNode, glowNode: glowNode, spawnElapsed: spawn.spawnDelay))
    }

    /// Renders a flat, hot neon-red heart: a hand-built bezier heart path (the reference art is
    /// softer than the ❤️ glyph), filled with a uniform base color and only two faint washes
    /// (lighter upper-left, deeper lower-right) for hint-of-volume shading — no dark rim stroke,
    /// no white specular dot, both of which read as candy/cartoon rather than the reference's
    /// uniform-material look. The surrounding bloom (see `spawnHeart`) carries the "glow" instead.
    /// Path anchors are lifted from a standard 32x29 heart glyph and rescaled to `pointSize`,
    /// flipping from the glyph's y-down authoring space into Core Graphics' y-up one.
    private static func heartTexture(textures: TextureFactory, pointSize: CGFloat) -> SKTexture {
        let width = pointSize
        let height = pointSize * (29.0 / 32.0)
        let canvasSize = CGSize(width: width, height: height)
        let key = "heart-\(Int(pointSize.rounded()))"

        return textures.texture(key: key, size: canvasSize) { cgContext, size in
            let scale = size.width / 32.0
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x * scale, y: (29 - y) * scale)
            }

            let path = CGMutablePath()
            path.move(to: point(16, 29))
            path.addCurve(to: point(0, 9.5), control1: point(16, 29), control2: point(0, 18))
            path.addCurve(to: point(9.5, 0), control1: point(0, 4.25), control2: point(4.25, 0))
            path.addCurve(to: point(16, 4), control1: point(12.5, 0), control2: point(15, 1.5))
            path.addCurve(to: point(22.5, 0), control1: point(17, 1.5), control2: point(19.5, 0))
            path.addCurve(to: point(32, 9.5), control1: point(27.75, 0), control2: point(32, 4.25))
            path.addCurve(to: point(16, 29), control1: point(32, 18), control2: point(16, 29))
            path.closeSubpath()

            cgContext.saveGState()
            cgContext.addPath(path)
            cgContext.clip()

            cgContext.setFillColor(baseColor.cgColor)
            cgContext.fill(CGRect(origin: .zero, size: size))

            // Reference hearts read as almost flat — these washes are corner accents, not a
            // highlight-to-shadow sweep across the whole shape, so most of the fill stays the
            // uniform base color.
            if let lightWash = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [lightWashColor.withAlphaComponent(0.16).cgColor, lightWashColor.withAlphaComponent(0).cgColor] as CFArray,
                locations: [0, 1]
            ) {
                let center = CGPoint(x: size.width * 0.32, y: size.height * 0.72)
                cgContext.drawRadialGradient(lightWash, startCenter: center, startRadius: 0, endCenter: center, endRadius: size.width * 0.4, options: [])
            }

            if let darkWash = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [darkWashColor.withAlphaComponent(0.14).cgColor, darkWashColor.withAlphaComponent(0).cgColor] as CFArray,
                locations: [0, 1]
            ) {
                let center = CGPoint(x: size.width * 0.68, y: size.height * 0.22)
                cgContext.drawRadialGradient(darkWash, startCenter: center, startRadius: 0, endCenter: center, endRadius: size.width * 0.4, options: [])
            }

            cgContext.restoreGState()
        }
    }
}
