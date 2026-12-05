import SpriteKit

/// FaceTime-style confetti: continuous emission across the full top edge, near/far depth
/// layering, and per-piece tumble/flip/flutter driven by the pure functions in
/// `ConfettiSimulation.swift` (so the motion itself is testable independent of SpriteKit).
///
/// Pieces are custom-animated `SKSpriteNode`s driven from an `update` tick — not an
/// `SKEmitterNode` — the flip-through-zero illusion and per-piece flutter phase need direct
/// control every frame that `SKEmitterNode`'s built-in parameters can't express.
///
/// Each piece gets a freshly allocated `SKSpriteNode` rather than one recycled from a pool.
/// Confetti pieces vary continuously in size/shape/color, so every reuse needs a fresh
/// `.texture` + `.size` assignment anyway — and reassigning both on an *existing* node that
/// previously held a differently-sized texture reliably produced a corrupted render (a huge
/// stretched streak using what looks like stale geometry from the node's previous texture) even
/// after resetting every other public `SKSpriteNode` property. Confetti's piece count is small
/// enough (tens of live nodes at once) that the allocation cost isn't worth that risk.
@MainActor
public final class ConfettiEffect: ReactionEffect {
    public static let defaultDuration: TimeInterval = 2.5

    private struct LivePiece {
        let node: SKSpriteNode
        let spawn: ConfettiPieceSpawn
        let spawnElapsed: TimeInterval
        let baseX: CGFloat
        let startY: CGFloat
        let fallDistance: CGFloat
        let fallDuration: TimeInterval
        let motionScale: Double
        let flipEnabled: Bool
    }

    /// Saturated palette matching the reference recording: red, orange, yellow, green, blue,
    /// purple, pink, cyan.
    private static let palette: [NSColor] = [
        NSColor(srgbRed: 0.93, green: 0.24, blue: 0.24, alpha: 1),
        NSColor(srgbRed: 0.98, green: 0.55, blue: 0.13, alpha: 1),
        NSColor(srgbRed: 0.98, green: 0.82, blue: 0.14, alpha: 1),
        NSColor(srgbRed: 0.22, green: 0.75, blue: 0.35, alpha: 1),
        NSColor(srgbRed: 0.20, green: 0.48, blue: 0.96, alpha: 1),
        NSColor(srgbRed: 0.58, green: 0.30, blue: 0.93, alpha: 1),
        NSColor(srgbRed: 0.96, green: 0.35, blue: 0.68, alpha: 1),
        NSColor(srgbRed: 0.16, green: 0.78, blue: 0.85, alpha: 1),
    ]

    private var container: SKNode?
    private var size: CGSize = .zero
    private var live: [LivePiece] = []
    private var spawnAccumulator: TimeInterval = 0
    private var isSpawning = false
    private var isWindingDown = false
    private var windDownStartElapsed: TimeInterval?
    private var reactionContext: ReactionContext?

    public init() {}

    public func begin(in container: SKNode, size: CGSize, context: ReactionContext) {
        self.container = container
        self.size = size
        self.reactionContext = context

        if context.reduceMotion {
            for _ in 0..<ConfettiParams.reduceMotionPieceCount {
                spawnPiece(elapsed: 0, context: context, reduceMotion: true)
            }
        } else {
            isSpawning = true
        }
    }

    public func update(deltaTime: TimeInterval, elapsed: TimeInterval) {
        guard let context = reactionContext else { return }
        lastKnownElapsed = elapsed

        if isSpawning {
            spawnAccumulator += deltaTime
            let interval = ConfettiParams.spawnInterval(intensity: context.intensity)
            while spawnAccumulator >= interval {
                spawnAccumulator -= interval
                spawnPiece(elapsed: elapsed, context: context, reduceMotion: false)
            }
        }

        var stillLive: [LivePiece] = []
        stillLive.reserveCapacity(live.count)
        for piece in live {
            let pieceElapsed = elapsed - piece.spawnElapsed
            let progress = ConfettiMotion.fallProgress(elapsed: pieceElapsed, fallDuration: piece.fallDuration)
            var alpha = ConfettiMotion.fadeAlpha(progress: progress)

            // Once wind-down starts, every airborne piece must finish fading within a bounded
            // window regardless of how far along its own (screen-height-scaled) fall is — a slow
            // far-layer piece spawned late in the emission window could otherwise still be
            // visible seconds after the effect is meant to be over.
            if let windDownStartElapsed {
                let windDownAlpha = ConfettiMotion.windDownAlpha(windDownElapsed: elapsed - windDownStartElapsed)
                alpha = min(alpha, windDownAlpha)
            }

            if progress >= 1 || alpha <= 0.001 {
                piece.node.removeFromParent()
                continue
            }

            let flutter = ConfettiMotion.flutterOffset(
                elapsed: pieceElapsed,
                amplitude: ConfettiParams.flutterAmplitude * CGFloat(piece.motionScale),
                frequency: piece.spawn.flutterFrequency,
                phase: piece.spawn.flutterPhase
            )
            piece.node.position = CGPoint(x: piece.baseX + flutter, y: piece.startY - piece.fallDistance * CGFloat(progress))
            piece.node.zRotation = ConfettiMotion.tumbleRotation(
                elapsed: pieceElapsed,
                rate: piece.spawn.tumbleRate * piece.motionScale,
                phase: piece.spawn.tumblePhase
            )
            piece.node.xScale = piece.flipEnabled
                ? ConfettiMotion.flipScale(elapsed: pieceElapsed, frequency: piece.spawn.flipFrequency, phase: piece.spawn.flipPhase)
                : 1
            piece.node.alpha = alpha

            stillLive.append(piece)
        }
        live = stillLive

        if isWindingDown, live.isEmpty {
            context.finish()
        }
    }

    public func windDown() {
        guard !isWindingDown else { return }
        isWindingDown = true
        isSpawning = false
        windDownStartElapsed = lastKnownElapsed
        if live.isEmpty {
            reactionContext?.finish()
        }
    }

    /// `windDown()` has no `elapsed` parameter — the engine only calls it, it doesn't pass a
    /// clock reading — so the effect tracks its own latest `elapsed` from `update` to timestamp
    /// when wind-down began.
    private var lastKnownElapsed: TimeInterval = 0

    private func spawnPiece(elapsed: TimeInterval, context: ReactionContext, reduceMotion: Bool) {
        guard let container else { return }

        let spawn = ConfettiSpawner.makePiece(random: context.random, palette: Self.palette.count)

        let baseAlpha: CGFloat = spawn.layer == .near ? 1.0 : 0.82
        let color = Self.palette[spawn.colorIndex].withAlphaComponent(baseAlpha)
        let pieceSize = CGSize(width: spawn.size, height: spawn.size / CGFloat(spawn.aspectRatio))

        let texture = spawn.shapeIsCircle
            ? context.textures.ellipse(size: pieceSize, color: color)
            : context.textures.roundedRect(size: pieceSize, color: color, cornerRadius: pieceSize.width * 0.2)

        let node = SKSpriteNode(texture: texture, size: pieceSize)
        node.zPosition = spawn.layer == .near ? 2 : 1
        container.addChild(node)

        let baseX = CGFloat(spawn.startXFraction) * size.width
        let startY = size.height + pieceSize.height * 2
        let fallDistance = size.height + pieceSize.height * 3
        // Frame-height-relative speed: both fallDistance and fallSpeed scale with `size.height`,
        // so the resulting fallDuration stays roughly constant across window sizes — a piece
        // reaches the same proportional depth into frame whether the window is 720pt or 1440pt.
        let fallSpeed = reduceMotion ? ConfettiParams.reduceMotionFallSpeed : spawn.fallSpeedFraction * Double(size.height)
        let fallDuration = TimeInterval(fallDistance) / max(fallSpeed, 1)

        node.position = CGPoint(x: baseX, y: startY)

        live.append(LivePiece(
            node: node,
            spawn: spawn,
            spawnElapsed: elapsed,
            baseX: baseX,
            startY: startY,
            fallDistance: fallDistance,
            fallDuration: fallDuration,
            motionScale: reduceMotion ? ConfettiParams.reduceMotionMotionScale : 1,
            flipEnabled: !reduceMotion
        ))
    }
}
