import SpriteKit

/// A single glass-bubble 👍, centered on screen: pop in with a spring overshoot and a tilt
/// wiggle, a glow ring that blooms behind it during the pop, a gentle idle float through the
/// hold, then a scale-up fade on the way out. Positioning is deliberately simple — no
/// gesture/subject anchoring — matching how this reaction actually renders.
///
/// Everything is a single centered node group, not a particle field, so the motion is driven
/// directly in `update()` from the pure curves in `ThumbsUpSimulation.swift` rather than through
/// `SKAction` — that keeps the choreography testable independent of SpriteKit and lets `windDown`
/// interrupt cleanly into the exit animation from any point.
@MainActor
public final class ThumbsUpEffect: ReactionEffect {
    public static let defaultDuration: TimeInterval = 3

    private enum Phase {
        case popIn
        case hold
        case exit
    }

    private struct LiveSatellite {
        let node: SKSpriteNode
        let spawn: ThumbsUpSatelliteSpawn
        let basePosition: CGPoint
    }

    private var container: SKNode?
    private var bubbleGroup: SKNode?
    private var glowNode: SKSpriteNode?
    private var satellites: [LiveSatellite] = []
    private var bubbleRadius: CGFloat = 0
    private var reactionContext: ReactionContext?

    private var phase: Phase = .popIn
    private var phaseStartElapsed: TimeInterval = 0
    private var currentElapsed: TimeInterval = 0
    private var isWindingDown = false
    private var reduceMotion = false
    private var baseY: CGFloat = 0

    public init() {}

    public func begin(in container: SKNode, size: CGSize, context: ReactionContext) {
        self.container = container
        self.reactionContext = context
        self.reduceMotion = context.reduceMotion

        let sizeMultiplier = CGFloat(ThumbsUpParams.bubbleSizeMultiplier(intensity: context.intensity))
        let bubbleDiameter = size.height * ThumbsUpParams.baseDiameterFraction * sizeMultiplier
        let centerX = size.width / 2
        baseY = size.height / 2

        let group = SKNode()
        group.position = CGPoint(x: centerX, y: baseY)
        group.zPosition = 1
        group.alpha = reduceMotion ? 0 : 1
        group.setScale(reduceMotion ? 1.0 : ThumbsUpParams.popScaleStart)

        let bubbleTexture = ThumbsUpBubbleTexture.make(diameter: bubbleDiameter, textures: context.textures)
        let bubbleSprite = SKSpriteNode(texture: bubbleTexture, size: CGSize(width: bubbleDiameter, height: bubbleDiameter))
        bubbleSprite.zPosition = 1
        group.addChild(bubbleSprite)

        let glyphHeight = bubbleDiameter * ThumbsUpParams.glyphDiameterFraction

        // Emissive bloom behind the glyph — present in both motion variants since it's the
        // icon's inherent look (Apple's reference glyph visibly spills light past the glass rim
        // onto the scene), not an animation. `.add` blend mode is what makes it read as light
        // rather than a translucent white disc; sized off the bubble (not the glyph) so it
        // actually clears the rim.
        let glyphGlowDiameter = bubbleDiameter * ThumbsUpParams.glyphGlowDiameterMultiple
        let glyphGlow = SKSpriteNode(
            texture: context.textures.radialGlow(diameter: glyphGlowDiameter, color: .white),
            size: CGSize(width: glyphGlowDiameter, height: glyphGlowDiameter)
        )
        glyphGlow.zPosition = 1.5
        glyphGlow.blendMode = .add
        glyphGlow.alpha = ThumbsUpParams.glyphGlowAlpha
        group.addChild(glyphGlow)

        let glyphTexture = ThumbsUpGlyphTexture.make(height: glyphHeight, textures: context.textures)
        let glyphSprite = SKSpriteNode(texture: glyphTexture, size: glyphTexture.size())
        glyphSprite.zPosition = 2
        group.addChild(glyphSprite)

        // Trailing satellite bubbles — a signature detail of the reference recording. Children
        // of `group` so they inherit its pop/exit scale and fade for free; they're invisible
        // (alpha 0) through the pop itself and only fade in once the hold phase begins, so
        // inheriting the pop's spring/tilt costs nothing visually.
        let satelliteCount = reduceMotion ? ThumbsUpParams.satelliteCountReduceMotion : ThumbsUpParams.satelliteCountStandard
        let bubbleRadius = bubbleDiameter / 2
        self.bubbleRadius = bubbleRadius
        satellites = (0..<satelliteCount).map { index in
            let spawn = ThumbsUpSatelliteSpawner.makeSatellite(index: index, random: context.random)
            let diameter = bubbleDiameter * spawn.sizeFraction
            let node = SKSpriteNode(
                texture: ThumbsUpBubbleTexture.make(diameter: diameter, textures: context.textures),
                size: CGSize(width: diameter, height: diameter)
            )
            let basePosition = ThumbsUpMotion.satelliteBasePosition(spawn: spawn, bubbleRadius: bubbleRadius)
            node.position = basePosition
            node.zPosition = 0.5
            node.alpha = reduceMotion ? 1 : 0
            group.addChild(node)
            return LiveSatellite(node: node, spawn: spawn, basePosition: basePosition)
        }

        container.addChild(group)
        bubbleGroup = group

        // No glow ring in reduce-motion: it exists to sell the spring pop, which reduce-motion
        // skips entirely in favor of a plain crossfade.
        if !reduceMotion {
            let glow = SKSpriteNode(
                texture: context.textures.radialGlow(diameter: bubbleDiameter, color: .white),
                size: CGSize(width: bubbleDiameter, height: bubbleDiameter)
            )
            glow.position = CGPoint(x: centerX, y: baseY)
            glow.zPosition = 0
            glow.alpha = 0
            container.addChild(glow)
            glowNode = glow
        }
    }

    public func update(deltaTime: TimeInterval, elapsed: TimeInterval) {
        currentElapsed = elapsed
        guard let group = bubbleGroup, let context = reactionContext else { return }

        switch phase {
        case .popIn:
            if reduceMotion {
                let t = elapsed / ThumbsUpParams.reduceMotionFadeDuration
                group.alpha = ThumbsUpMotion.crossfadeAlpha(progress: t)
                if t >= 1 {
                    phase = .hold
                    phaseStartElapsed = elapsed
                }
            } else {
                let t = elapsed / ThumbsUpParams.popDuration
                group.setScale(ThumbsUpMotion.popScale(progress: t))
                group.zRotation = CGFloat(ThumbsUpMotion.popTiltDegrees(progress: t) * .pi / 180)

                if let glow = glowNode {
                    let glowT = elapsed / ThumbsUpParams.glowDuration
                    glow.setScale(ThumbsUpMotion.glowScale(progress: glowT))
                    glow.alpha = glowT >= 1 ? 0 : ThumbsUpMotion.glowAlpha(progress: glowT)
                }

                if t >= 1 {
                    group.zRotation = 0
                    phase = .hold
                    phaseStartElapsed = elapsed
                }
            }

        case .hold:
            if !reduceMotion {
                let floatElapsed = elapsed - phaseStartElapsed
                group.position.y = baseY + ThumbsUpMotion.idleFloatOffset(elapsed: floatElapsed)

                for satellite in satellites {
                    let appearElapsed = floatElapsed - ThumbsUpParams.satelliteAppearDelay
                    guard appearElapsed > 0 else { continue }
                    satellite.node.alpha = ThumbsUpMotion.satelliteFadeInAlpha(elapsed: appearElapsed)
                    let drift = ThumbsUpMotion.satelliteDriftOffset(elapsed: appearElapsed, spawn: satellite.spawn)
                    let travel = ThumbsUpMotion.satelliteTravelOffset(
                        elapsed: appearElapsed,
                        spawn: satellite.spawn,
                        bubbleRadius: bubbleRadius
                    )
                    satellite.node.position = CGPoint(
                        x: satellite.basePosition.x + travel.x + drift.x,
                        y: satellite.basePosition.y + travel.y + drift.y
                    )
                }
            }
            if isWindingDown {
                phase = .exit
                phaseStartElapsed = elapsed
            }

        case .exit:
            let duration = reduceMotion ? ThumbsUpParams.reduceMotionFadeDuration : ThumbsUpParams.exitDuration
            let t = (elapsed - phaseStartElapsed) / duration

            if reduceMotion {
                group.alpha = 1 - ThumbsUpMotion.crossfadeAlpha(progress: t)
            } else {
                group.setScale(ThumbsUpMotion.exitScale(progress: t))
                group.alpha = ThumbsUpMotion.exitAlpha(progress: t)
            }

            if t >= 1 {
                group.removeFromParent()
                glowNode?.removeFromParent()
                bubbleGroup = nil
                glowNode = nil
                satellites = []
                context.finish()
            }
        }
    }

    public func windDown() {
        guard !isWindingDown else { return }
        isWindingDown = true
        // Whatever phase we're in — mid pop-in or mid hold — jump straight to the exit
        // animation. In practice `windDown` fires at `defaultDuration` (3s), long after the
        // 0.45s pop, so this is always a hold -> exit transition.
        if phase != .exit {
            phase = .exit
            phaseStartElapsed = currentElapsed
        }
    }
}
