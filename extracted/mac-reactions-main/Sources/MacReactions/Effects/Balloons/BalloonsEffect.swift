import SpriteKit

/// Multicoloured glossy balloons that rise from below the bottom edge on a staggered spawn
/// schedule, pendulum-sway as they climb, and drift off past the top — a steady rising stream
/// rather than a single burst, matching the reference recording.
///
/// Balloon body, knot, and string are drawn as one texture per palette color (`TextureFactory`
/// caches each), and per-balloon size variance comes from `SKSpriteNode.size`, not a second
/// texture per scale — the texture cache stays at exactly `palette.count` entries no matter how
/// many balloons a play spawns. The sway/tilt math lives in `BalloonsSimulation.swift` so it's
/// testable independent of SpriteKit.
@MainActor
public final class BalloonsEffect: ReactionEffect {
    public static let defaultDuration: TimeInterval = 6

    private struct LiveBalloon {
        let node: SKSpriteNode
        let spawn: BalloonSpawn
        let spawnElapsed: TimeInterval
        let baseX: CGFloat
        let startY: CGFloat
        /// Resolved pt/s for this balloon's scene, from `spawn.speedFraction * sceneHeight`.
        let speed: Double
        /// Half the body's height only — the rise/exit envelope is governed by the balloon
        /// itself, not by however long the trailing string happens to be.
        let bodyHalfHeight: CGFloat
    }

    /// Canonical texture resolution; every balloon's actual on-screen size comes from scaling
    /// `SKSpriteNode.size`, so this only needs to be sharp enough for the largest scale (1.15x).
    /// Body dimensions are ~1.7x a first-pass estimate that read too small against the
    /// reference (mid-size balloon should span roughly 15-25% of a 720p frame's height, not
    /// 10-12%). String is 1.5x the body's height — long and clearly trailing, matching the
    /// reference, versus the earlier stub-length string that all but disappeared on light
    /// backgrounds.
    private enum TextureLayout {
        static let bodyWidth: CGFloat = 108
        static let bodyHeight: CGFloat = 140
        static let knotHeight: CGFloat = 14
        static let stringLength: CGFloat = bodyHeight * 1.5
        static let size = CGSize(width: bodyWidth, height: bodyHeight + knotHeight + stringLength)

        /// The sprite's anchor sits at the body's own center (not the texture's geometric
        /// center), so `node.position` tracks the balloon itself and the rise/exit math is
        /// independent of string length — the string is free to be as long as the reference
        /// wants without dragging out how long a balloon takes to enter or leave frame.
        static let bodyAnchor = CGPoint(x: 0.5, y: (stringLength + knotHeight + bodyHeight / 2) / size.height)
    }

    /// Palette from the reference recording: magenta/pink, green, orange, blue, red, purple, yellow.
    private static let palette: [NSColor] = [
        NSColor(srgbRed: 0.86, green: 0.24, blue: 0.62, alpha: 1),
        NSColor(srgbRed: 0.30, green: 0.78, blue: 0.36, alpha: 1),
        NSColor(srgbRed: 0.98, green: 0.55, blue: 0.13, alpha: 1),
        NSColor(srgbRed: 0.27, green: 0.56, blue: 0.95, alpha: 1),
        NSColor(srgbRed: 0.90, green: 0.20, blue: 0.20, alpha: 1),
        NSColor(srgbRed: 0.56, green: 0.31, blue: 0.86, alpha: 1),
        NSColor(srgbRed: 0.98, green: 0.82, blue: 0.15, alpha: 1),
    ]

    private var container: SKNode?
    private var size: CGSize = .zero
    private var pool: NodePool?
    private var schedule: [BalloonSpawn] = []
    private var nextSpawnIndex = 0
    private var live: [LiveBalloon] = []
    private var isSpawning = false
    private var isWindingDown = false
    private var reactionContext: ReactionContext?

    public init() {}

    public func begin(in container: SKNode, size: CGSize, context: ReactionContext) {
        self.container = container
        self.size = size
        self.reactionContext = context

        let pool = NodePool { SKSpriteNode() }
        pool.preWarm(count: 20)
        self.pool = pool

        let count = context.reduceMotion ? BalloonsParams.reduceMotionCount : BalloonsParams.balloonCount(intensity: context.intensity)
        schedule = BalloonsSpawner.makeSchedule(
            count: count,
            random: context.random,
            paletteCount: Self.palette.count,
            reduceMotion: context.reduceMotion
        )
        isSpawning = true
    }

    public func update(deltaTime: TimeInterval, elapsed: TimeInterval) {
        guard let context = reactionContext, let pool else { return }

        if isSpawning {
            while nextSpawnIndex < schedule.count, elapsed >= schedule[nextSpawnIndex].spawnDelay {
                spawnBalloon(schedule[nextSpawnIndex], elapsed: elapsed, context: context, pool: pool)
                nextSpawnIndex += 1
            }
        }

        var stillLive: [LiveBalloon] = []
        stillLive.reserveCapacity(live.count)
        for balloon in live {
            let pieceElapsed = elapsed - balloon.spawnElapsed
            let y = BalloonsMotion.riseY(startY: balloon.startY, elapsed: pieceElapsed, speed: balloon.speed)

            if BalloonsMotion.hasExitedTop(y: y, halfHeight: balloon.bodyHalfHeight, sceneHeight: size.height) {
                pool.release(balloon.node)
                continue
            }

            let sway = BalloonsMotion.swayOffsetX(
                elapsed: pieceElapsed,
                amplitude: balloon.spawn.swayAmplitude,
                frequency: balloon.spawn.swayFrequency,
                phase: balloon.spawn.swayPhase
            )
            let tilt = BalloonsMotion.tiltRotation(
                elapsed: pieceElapsed,
                amplitude: balloon.spawn.tiltAmplitude,
                frequency: balloon.spawn.swayFrequency,
                phase: balloon.spawn.swayPhase
            )

            balloon.node.position = CGPoint(x: balloon.baseX + sway, y: y)
            balloon.node.zRotation = tilt
            stillLive.append(balloon)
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
        if live.isEmpty {
            reactionContext?.finish()
        }
    }

    private func spawnBalloon(_ spawn: BalloonSpawn, elapsed: TimeInterval, context: ReactionContext, pool: NodePool) {
        guard let container else { return }

        let node = pool.acquire()
        let textureSize = TextureLayout.size
        let colorIndex = spawn.colorIndex % Self.palette.count
        node.texture = context.textures.texture(key: "balloon-\(colorIndex)", size: textureSize) { cgContext, canvasSize in
            Self.drawBalloon(into: cgContext, size: canvasSize, color: Self.palette[colorIndex])
        }
        node.size = CGSize(width: textureSize.width * spawn.scale, height: textureSize.height * spawn.scale)
        node.anchorPoint = TextureLayout.bodyAnchor
        node.alpha = spawn.isBackLayer ? BalloonsParams.backLayerAlpha : 1
        node.zPosition = spawn.isBackLayer ? 1 : 2
        node.zRotation = 0
        node.removeFromParent()
        container.addChild(node)

        let bodyHalfHeight = TextureLayout.bodyHeight / 2 * spawn.scale
        let baseX = CGFloat(spawn.startXFraction) * size.width
        // Starts with the body itself (not the trailing string) fully below the bottom edge, so
        // the rise into view reads clean without waiting on the string's own length. Margin kept
        // tight (not the full body height) since every extra point here adds to the worst-case
        // rise time budgeted against the reference's ~5.5s exit target.
        let startY = -bodyHalfHeight * 1.15
        node.position = CGPoint(x: baseX, y: startY)

        let speed = BalloonsMotion.resolvedSpeed(speedFraction: spawn.speedFraction, sceneHeight: size.height)

        live.append(LiveBalloon(
            node: node,
            spawn: spawn,
            spawnElapsed: elapsed,
            baseX: baseX,
            startY: startY,
            speed: speed,
            bodyHalfHeight: bodyHalfHeight
        ))
    }

    /// Draws one balloon — body, knot, and trailing string — into a texture. The body is a clipped
    /// ellipse filled with a radial gradient centered off-axis (upper-left of true center), which
    /// is what reads as "glossy sphere lit from one side" at a glance, reinforced by a small
    /// separate specular highlight blob in the same spot.
    private static func drawBalloon(into context: CGContext, size: CGSize, color: NSColor) {
        let stringLength = TextureLayout.stringLength
        let knotHeight = TextureLayout.knotHeight
        let bodyRect = CGRect(x: 0, y: stringLength + knotHeight, width: TextureLayout.bodyWidth, height: TextureLayout.bodyHeight)

        let light = color.mixed(withWhiteFraction: 0.55)
        let dark = color.mixed(withWhiteFraction: -0.35)
        let highlightCenter = CGPoint(x: bodyRect.minX + bodyRect.width * 0.34, y: bodyRect.minY + bodyRect.height * 0.7)

        context.saveGState()
        context.addEllipse(in: bodyRect)
        context.clip()
        if let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [light.cgColor, color.cgColor, dark.cgColor] as CFArray,
            locations: [0, 0.55, 1]
        ) {
            context.drawRadialGradient(
                gradient,
                startCenter: highlightCenter,
                startRadius: 0,
                endCenter: CGPoint(x: bodyRect.midX, y: bodyRect.midY),
                endRadius: bodyRect.width * 0.95,
                options: [.drawsAfterEndLocation]
            )
        }
        context.restoreGState()

        context.setStrokeColor(dark.withAlphaComponent(0.5).cgColor)
        context.setLineWidth(max(TextureLayout.bodyWidth * 0.012, 0.6))
        context.strokeEllipse(in: bodyRect.insetBy(dx: 0.5, dy: 0.5))

        let highlightSize = CGSize(width: bodyRect.width * 0.26, height: bodyRect.height * 0.16)
        let highlightRect = CGRect(
            x: highlightCenter.x - highlightSize.width / 2,
            y: highlightCenter.y + bodyRect.height * 0.08,
            width: highlightSize.width,
            height: highlightSize.height
        )
        context.setFillColor(NSColor.white.withAlphaComponent(0.55).cgColor)
        context.addEllipse(in: highlightRect)
        context.fillPath()

        let knotWidth = bodyRect.width * 0.14
        let knotBase = CGPoint(x: bodyRect.midX, y: bodyRect.minY)
        let knotPath = CGMutablePath()
        knotPath.move(to: CGPoint(x: knotBase.x - knotWidth / 2, y: knotBase.y))
        knotPath.addLine(to: CGPoint(x: knotBase.x + knotWidth / 2, y: knotBase.y))
        knotPath.addLine(to: CGPoint(x: knotBase.x, y: stringLength))
        knotPath.closeSubpath()
        context.addPath(knotPath)
        context.setFillColor(dark.cgColor)
        context.fillPath()

        let stringPath = CGMutablePath()
        stringPath.move(to: CGPoint(x: knotBase.x, y: stringLength))
        stringPath.addCurve(
            to: CGPoint(x: knotBase.x, y: 0),
            control1: CGPoint(x: knotBase.x + TextureLayout.bodyWidth * 0.12, y: stringLength * 0.66),
            control2: CGPoint(x: knotBase.x - TextureLayout.bodyWidth * 0.12, y: stringLength * 0.33)
        )
        context.addPath(stringPath)
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        context.setLineWidth(max(TextureLayout.bodyWidth * 0.02, 1.1))
        context.setLineCap(.round)
        context.strokePath()
    }
}

private extension NSColor {
    /// Blends this color toward white (positive `fraction`) or black (negative), for cheap
    /// lighter/darker shading variants without hand-picking a second palette color.
    func mixed(withWhiteFraction fraction: CGFloat) -> NSColor {
        guard let rgb = usingColorSpace(.deviceRGB) else { return self }
        let target: CGFloat = fraction >= 0 ? 1 : 0
        let amount = min(max(abs(fraction), 0), 1)
        func blend(_ component: CGFloat) -> CGFloat { component + (target - component) * amount }
        return NSColor(
            srgbRed: blend(rgb.redComponent),
            green: blend(rgb.greenComponent),
            blue: blend(rgb.blueComponent),
            alpha: rgb.alphaComponent
        )
    }
}
