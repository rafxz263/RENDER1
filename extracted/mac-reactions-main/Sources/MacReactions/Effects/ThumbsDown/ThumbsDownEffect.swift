import SpriteKit

/// A single 👎 inside a translucent glass bubble, popping in center-screen with a spring
/// overshoot, then sinking slowly as it holds, then deflating and fading out. Same glass-bubble
/// visual language as thumbs-up, but the choreography diverges on purpose: this one sinks and
/// shrinks instead of floating and celebrating, so the two reactions read as opposites even
/// though they share a silhouette.
///
/// A single custom-animated `SKSpriteNode` pair (bubble + glyph), not an `SKEmitterNode` — there's
/// only ever one bubble, and its pop-in/sink/deflate motion needs frame-by-frame control that an
/// emitter's built-in parameters can't express. All timing math lives in
/// `ThumbsDownSimulation.swift` as pure functions so the choreography is unit-testable without
/// SpriteKit.
@MainActor
public final class ThumbsDownEffect: ReactionEffect {
    public static let defaultDuration: TimeInterval = 3

    private var reactionContext: ReactionContext?
    private var reduceMotion = false
    private var basePosition: CGPoint = .zero
    private var tiltPhase: Double = 0

    private var bubbleNode: SKSpriteNode?
    private var glowNode: SKSpriteNode?
    private var glyphGlowNode: SKSpriteNode?
    private var satelliteNodes: [(node: SKSpriteNode, spawn: ThumbsDownSatelliteSpawn)] = []
    private var bubbleRadius: CGFloat = 0

    private var isWindingDown = false
    private var windDownStartElapsed: TimeInterval?
    private var hasFinished = false

    public init() {}

    public func begin(in container: SKNode, size: CGSize, context: ReactionContext) {
        reactionContext = context
        reduceMotion = context.reduceMotion

        let diameter = ThumbsDownParams.bubbleDiameter(sceneHeight: size.height, intensity: context.intensity)
        let jitterX = size.width * ThumbsDownParams.positionJitterFraction * context.random.cgFloat(in: -1...1)
        basePosition = CGPoint(x: size.width / 2 + jitterX, y: size.height / 2)
        tiltPhase = context.random.double(in: 0...(2 * .pi))

        if !reduceMotion {
            let glow = SKSpriteNode(texture: context.textures.radialGlow(
                diameter: diameter * 1.7,
                color: NSColor(srgbRed: 0.72, green: 0.79, blue: 0.86, alpha: 1)
            ))
            glow.position = basePosition
            glow.alpha = 0
            glow.zPosition = 0
            container.addChild(glow)
            glowNode = glow
        }

        let bubbleTexture = context.textures.texture(
            key: "thumbsDown-bubble-\(Int(diameter.rounded()))",
            size: CGSize(width: diameter, height: diameter),
            draw: Self.drawBubble
        )
        let bubble = SKSpriteNode(texture: bubbleTexture)
        bubble.position = basePosition
        bubble.zPosition = 1
        bubble.setScale(reduceMotion ? 1 : ThumbsDownParams.popInStartScale)
        bubble.alpha = reduceMotion ? 0 : 1
        container.addChild(bubble)
        bubbleNode = bubble

        let emojiDiameter = diameter * ThumbsDownParams.emojiDiameterFraction
        let glyphTexture = EmojiTexture.make("👎", pointSize: emojiDiameter)
        // The glyph is composited as a white/silver silhouette rather than Apple Color Emoji's
        // natural skin tone, matching the reference's glass-bubble glyph. SKSpriteNode's
        // colorBlendFactor is the usual way to do this, but it doesn't reach the rendered pixels
        // here (confirmed: the node's color/blendFactor are set correctly at runtime, yet sampled
        // output pixels are still the emoji's native yellow/orange) — so the silhouette is instead
        // baked directly by using the glyph's own alpha channel as a Core Graphics clip mask.
        let silhouetteTexture = context.textures.texture(
            key: "thumbsDown-glyph-\(Int(emojiDiameter.rounded()))",
            size: glyphTexture.size(),
            draw: { drawContext, drawSize in
                let rect = CGRect(origin: .zero, size: drawSize)
                drawContext.saveGState()
                drawContext.clip(to: rect, mask: glyphTexture.cgImage())
                drawContext.setFillColor(NSColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1).cgColor)
                drawContext.fill(rect)
                drawContext.restoreGState()
            }
        )
        let emoji = SKSpriteNode(texture: silhouetteTexture)
        emoji.zPosition = 1.5
        bubble.addChild(emoji)

        if !reduceMotion {
            // The reference glyph reads as a light source, not a flat cutout — an additive glow
            // sized to spill past the glyph's edges behind it.
            let glyphGlow = SKSpriteNode(texture: context.textures.radialGlow(
                diameter: emojiDiameter * ThumbsDownParams.glyphGlowDiameterFraction,
                color: .white
            ))
            glyphGlow.blendMode = .add
            glyphGlow.zPosition = 1.2
            glyphGlow.alpha = 0
            bubble.addChild(glyphGlow)
            glyphGlowNode = glyphGlow

            // Small trailing "empty" bubbles lower-right of the main one. They're children of
            // `bubble`, so their local positions are in the bubble's own unscaled coordinate
            // space — the parent's pop-in/sink/exit transforms carry them along for free.
            let radius = diameter / 2
            self.bubbleRadius = radius
            let satellites = ThumbsDownSatelliteSpawner.makeSatellites(random: context.random)
            for spawn in satellites {
                let satelliteDiameter = diameter * spawn.sizeFraction
                let satelliteTexture = context.textures.texture(
                    key: "thumbsDown-satellite-\(Int(satelliteDiameter.rounded()))",
                    size: CGSize(width: satelliteDiameter, height: satelliteDiameter),
                    draw: Self.drawSatelliteBubble
                )
                let satellite = SKSpriteNode(texture: satelliteTexture)
                satellite.position = CGPoint(x: spawn.offsetXFraction * radius, y: spawn.offsetYFraction * radius)
                satellite.zPosition = 0.8
                satellite.setScale(0)
                satellite.alpha = 0
                bubble.addChild(satellite)
                satelliteNodes.append((node: satellite, spawn: spawn))
            }
        }
    }

    public func update(deltaTime: TimeInterval, elapsed: TimeInterval) {
        guard let bubble = bubbleNode, !hasFinished else { return }

        if isWindingDown, windDownStartElapsed == nil {
            windDownStartElapsed = elapsed
        }
        let exitElapsed = windDownStartElapsed.map { elapsed - $0 }

        if reduceMotion {
            updateReduceMotion(bubble: bubble, elapsed: elapsed, exitElapsed: exitElapsed)
            return
        }

        let popInDuration = ThumbsDownParams.popInDuration
        let popInScale = ThumbsDownMotion.popInScale(elapsed: elapsed, duration: popInDuration, startScale: ThumbsDownParams.popInStartScale)
        let tilt = ThumbsDownMotion.tiltWiggle(
            elapsed: elapsed,
            duration: popInDuration,
            amplitude: ThumbsDownParams.tiltWiggleAmplitude,
            frequency: ThumbsDownParams.tiltWiggleFrequency,
            phase: tiltPhase
        )
        let sink = ThumbsDownMotion.sinkOffset(elapsed: elapsed, popInDuration: popInDuration, rate: ThumbsDownParams.sinkRate)

        var scale = popInScale
        var alpha = 1.0
        if let exitElapsed {
            let progress = ThumbsDownMotion.exitProgress(exitElapsed: exitElapsed, duration: ThumbsDownParams.exitDuration)
            scale = popInScale * ThumbsDownMotion.exitScale(progress: progress, toScale: ThumbsDownParams.exitScaleTo)
            alpha = ThumbsDownMotion.exitAlpha(progress: progress)
            if progress >= 1 {
                finish()
                return
            }
        }

        bubble.setScale(CGFloat(scale))
        bubble.zRotation = CGFloat(tilt)
        bubble.alpha = CGFloat(alpha)
        bubble.position = CGPoint(x: basePosition.x, y: basePosition.y + sink)

        if let glow = glowNode {
            let glowAlpha = ThumbsDownMotion.glowAlpha(
                elapsed: elapsed,
                popInDuration: popInDuration,
                peak: ThumbsDownParams.glowPeakAlpha,
                fadeDuration: ThumbsDownParams.glowFadeDuration
            )
            glow.alpha = CGFloat(glowAlpha) * CGFloat(alpha)
            glow.setScale(CGFloat(scale))
            glow.position = bubble.position
        }

        // `glyphGlow` and the satellites are children of `bubble`, so its scale/position/exit
        // alpha already cascades to them — only their own entrance progress needs setting here.
        if let glyphGlow = glyphGlowNode {
            let rampAlpha = ThumbsDownMotion.glyphGlowAlpha(
                elapsed: elapsed,
                rampDuration: ThumbsDownParams.glyphGlowRampDuration,
                peak: ThumbsDownParams.glyphGlowPeakAlpha
            )
            glyphGlow.alpha = CGFloat(rampAlpha)
        }

        for (node, spawn) in satelliteNodes {
            let appear = ThumbsDownMotion.satelliteAppear(elapsed: elapsed, appearAt: spawn.appearAt, duration: ThumbsDownParams.satelliteAppearDuration)
            node.alpha = CGFloat(appear)
            node.setScale(CGFloat(appear))
            let travel = ThumbsDownMotion.satelliteTravelFractions(elapsed: elapsed, spawn: spawn)
            node.position = CGPoint(
                x: (spawn.offsetXFraction + travel.x) * bubbleRadius,
                y: (spawn.offsetYFraction + travel.y) * bubbleRadius
            )
        }
    }

    private func updateReduceMotion(bubble: SKSpriteNode, elapsed: TimeInterval, exitElapsed: TimeInterval?) {
        bubble.position = basePosition
        if let exitElapsed {
            let fadeOut = ThumbsDownMotion.fadeOutAlpha(exitElapsed: exitElapsed, duration: ThumbsDownParams.reduceMotionFadeOutDuration)
            bubble.alpha = CGFloat(fadeOut)
            if exitElapsed >= ThumbsDownParams.reduceMotionFadeOutDuration {
                finish()
            }
        } else {
            let fadeIn = ThumbsDownMotion.fadeInAlpha(elapsed: elapsed, duration: ThumbsDownParams.reduceMotionFadeInDuration)
            bubble.alpha = CGFloat(fadeIn)
        }
    }

    public func windDown() {
        guard !isWindingDown else { return }
        isWindingDown = true
    }

    private func finish() {
        guard !hasFinished else { return }
        hasFinished = true
        reactionContext?.finish()
    }

    /// Translucent grey soap-bubble sphere: a lightened radial fill, a neutral base rim, a
    /// soap-film iridescent fringe (two opposing colour arcs, like a real bubble's thin-film
    /// interference), and a small curved specular highlight upper-left. Shared by the main bubble
    /// and the smaller trailing satellites, which reuse this at their own size.
    private static func drawBubble(_ context: CGContext, _ size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = size.width / 2
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        if let fillGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                NSColor(srgbRed: 0.92, green: 0.94, blue: 0.96, alpha: 0.34).cgColor,
                NSColor(srgbRed: 0.82, green: 0.85, blue: 0.89, alpha: 0.08).cgColor,
            ] as CFArray,
            locations: [0, 1]
        ) {
            context.saveGState()
            context.addEllipse(in: rect.insetBy(dx: 1, dy: 1))
            context.clip()
            context.drawRadialGradient(fillGradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
            context.restoreGState()
        }

        context.setStrokeColor(NSColor(srgbRed: 0.90, green: 0.93, blue: 0.96, alpha: 0.6).cgColor)
        context.setLineWidth(max(size.width * 0.014, 1))
        context.strokeEllipse(in: rect.insetBy(dx: size.width * 0.02, dy: size.width * 0.02))

        let rimRadius = radius - size.width * 0.02
        drawIridescentArc(
            context, center: center, radius: rimRadius, startDegrees: 15, endDegrees: 150,
            color: NSColor(srgbRed: 0.55, green: 0.92, blue: 0.85, alpha: 1), baseLineWidth: size.width * 0.05
        )
        drawIridescentArc(
            context, center: center, radius: rimRadius, startDegrees: 195, endDegrees: 330,
            color: NSColor(srgbRed: 0.80, green: 0.55, blue: 0.95, alpha: 1), baseLineWidth: size.width * 0.05
        )

        let highlightCenter = CGPoint(x: size.width * 0.32, y: size.height * 0.68)
        let highlightRadius = size.width * 0.20
        if let highlightGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                NSColor.white.withAlphaComponent(0.9).cgColor,
                NSColor.white.withAlphaComponent(0).cgColor,
            ] as CFArray,
            locations: [0, 1]
        ) {
            context.drawRadialGradient(highlightGradient, startCenter: highlightCenter, startRadius: 0, endCenter: highlightCenter, endRadius: highlightRadius, options: [])
        }
    }

    /// The trailing satellite bubbles read as fainter background bubbles in the reference, not
    /// small copies of the hero bubble — a plain thin rim and a much more transparent fill, no
    /// iridescent fringe, so they don't compete with the main glass sphere for attention.
    private static func drawSatelliteBubble(_ context: CGContext, _ size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = size.width / 2
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        if let fillGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                NSColor(srgbRed: 0.90, green: 0.92, blue: 0.94, alpha: 0.07).cgColor,
                NSColor(srgbRed: 0.80, green: 0.83, blue: 0.87, alpha: 0.01).cgColor,
            ] as CFArray,
            locations: [0, 1]
        ) {
            context.saveGState()
            context.addEllipse(in: rect.insetBy(dx: 1, dy: 1))
            context.clip()
            context.drawRadialGradient(fillGradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
            context.restoreGState()
        }

        context.setStrokeColor(NSColor(srgbRed: 0.90, green: 0.93, blue: 0.96, alpha: 0.35).cgColor)
        context.setLineWidth(max(size.width * 0.016, 1))
        context.strokeEllipse(in: rect.insetBy(dx: size.width * 0.02, dy: size.width * 0.02))

        // A small, tight catch-light rather than a broad glow — at this size a large soft
        // highlight reads as a solid filled ball instead of a thin transparent rim.
        let highlightCenter = CGPoint(x: size.width * 0.32, y: size.height * 0.68)
        let highlightRadius = size.width * 0.13
        if let highlightGradient = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                NSColor.white.withAlphaComponent(0.4).cgColor,
                NSColor.white.withAlphaComponent(0).cgColor,
            ] as CFArray,
            locations: [0, 1]
        ) {
            context.drawRadialGradient(highlightGradient, startCenter: highlightCenter, startRadius: 0, endCenter: highlightCenter, endRadius: highlightRadius, options: [])
        }
    }

    /// A soft colour fringe along part of the rim, approximated as three concentric strokes of
    /// decreasing width and increasing alpha (a narrow bright core inside a wider soft halo) —
    /// Core Graphics has no per-point gradient-along-a-stroke primitive, so this stacking is the
    /// cheap substitute for a true thin-film interference gradient.
    private static func drawIridescentArc(_ context: CGContext, center: CGPoint, radius: CGFloat, startDegrees: CGFloat, endDegrees: CGFloat, color: NSColor, baseLineWidth: CGFloat) {
        let startRadians = startDegrees * .pi / 180
        let endRadians = endDegrees * .pi / 180
        for (widthScale, alpha): (CGFloat, CGFloat) in [(1.0, 0.16), (0.6, 0.28), (0.3, 0.4)] {
            context.beginPath()
            context.addArc(center: center, radius: radius, startAngle: startRadians, endAngle: endRadians, clockwise: false)
            context.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
            context.setLineWidth(baseLineWidth * widthScale)
            context.setLineCap(.round)
            context.strokePath()
        }
    }
}
