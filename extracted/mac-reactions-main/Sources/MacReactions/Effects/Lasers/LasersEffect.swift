import SpriteKit

/// FaceTime-style lasers: a white-hot glow core, several drifting volumetric fog clouds, and a
/// handful of soft beams sweeping outward — all tinted together by a continuously cycling hue
/// (purple → pink/red → yellow → green → cyan). Every element is a persistent sprite tuned each
/// frame by the pure functions in `LasersSimulation.swift`, rather than a spawn stream: the
/// reference recording shows a fixed composition that breathes and drifts, not particles falling
/// or bursting.
@MainActor
public final class LasersEffect: ReactionEffect {
    public static let defaultDuration: TimeInterval = 5.5

    private static let hueSaturation: CGFloat = 0.85
    private static let hueBrightness: CGFloat = 1.0

    private struct FogCloud {
        let node: SKSpriteNode
        let spawn: LaserFogSpawn
        let baseX: CGFloat
        let baseY: CGFloat
    }

    private struct Beam {
        let node: SKSpriteNode
        let spawn: LaserBeamSpawn
    }

    private var size: CGSize = .zero
    private var reactionContext: ReactionContext?

    private var coreNode: SKSpriteNode?
    private var haloNode: SKSpriteNode?
    private var ambientTintNode: SKSpriteNode?
    private var fogClouds: [FogCloud] = []
    private var beams: [Beam] = []

    private var isWindingDown = false
    private var windDownElapsed: TimeInterval?

    public init() {}

    public func begin(in container: SKNode, size: CGSize, context: ReactionContext) {
        self.size = size
        self.reactionContext = context

        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let minDimension = min(size.width, size.height)

        // Spec point (d): the whole composition tints the frame, not just the discrete fog
        // clouds — a faint full-scene wash sitting behind everything else.
        let tintTexture = context.textures.roundedRect(size: size, color: .white, cornerRadius: 0)
        let tint = SKSpriteNode(texture: tintTexture)
        tint.size = size
        tint.position = center
        tint.colorBlendFactor = 1
        tint.blendMode = .alpha
        tint.zPosition = -1
        tint.alpha = 0
        container.addChild(tint)
        ambientTintNode = tint

        // Bloom is two layers, not one: a large, fully hue-tinted halo underneath, and a small,
        // near-pure-white hot disc on top. A single sprite can't be "white in the middle, colored
        // at the rim" — `colorBlendFactor` tints a sprite uniformly — so that read comes from
        // compositing these two instead.
        let haloDiameter = minDimension * LasersParams.haloDiameterFraction
        let halo = SKSpriteNode(texture: context.textures.radialGlow(diameter: haloDiameter, color: .white))
        halo.size = CGSize(width: haloDiameter, height: haloDiameter)
        halo.position = center
        halo.blendMode = .add
        halo.colorBlendFactor = 1
        halo.zPosition = 1.5
        halo.alpha = 0
        container.addChild(halo)
        haloNode = halo

        let coreDiameter = minDimension * LasersParams.coreHotDiameterFraction
        let core = SKSpriteNode(texture: makeCoreHotTexture(context: context))
        core.size = CGSize(width: coreDiameter, height: coreDiameter)
        core.position = center
        core.blendMode = .add
        core.colorBlendFactor = LasersParams.coreColorBlendFactor
        core.zPosition = 2
        core.alpha = 0
        container.addChild(core)
        coreNode = core

        let fogTextures = (0..<LasersParams.fogTextureVariantCount).map { makeFogTexture(variant: $0, context: context) }
        let cloudCount = context.reduceMotion
            ? LasersParams.reduceMotionFogCloudCount
            : LasersParams.fogCloudCount(intensity: context.intensity)
        for _ in 0..<cloudCount {
            let spawn = LaserFogSpawner.makeCloud(random: context.random)
            let node = SKSpriteNode(texture: fogTextures[spawn.textureVariant])
            let diameter = minDimension * spawn.diameterFraction
            node.size = CGSize(width: diameter, height: diameter)
            let baseX = CGFloat(spawn.xFraction) * size.width
            let baseY = CGFloat(spawn.yFraction) * size.height
            node.position = CGPoint(x: baseX, y: baseY)
            node.colorBlendFactor = 1
            node.zPosition = 0
            node.alpha = 0
            container.addChild(node)
            fogClouds.append(FogCloud(node: node, spawn: spawn, baseX: baseX, baseY: baseY))
        }

        // Reduce Motion drops beams entirely per spec — a static glow plus a hue crossfade,
        // no sweeping shafts.
        if !context.reduceMotion {
            let beamTexture = makeBeamTexture(context: context)
            let beamCount = LasersParams.beamCount(intensity: context.intensity)
            for _ in 0..<beamCount {
                let spawn = LaserBeamSpawner.makeBeam(random: context.random)
                let node = SKSpriteNode(texture: beamTexture)
                node.anchorPoint = CGPoint(x: 0, y: 0.5)
                let length = max(size.width, size.height) * 0.7 * spawn.lengthMultiplier
                let width = minDimension * spawn.widthFraction
                node.size = CGSize(width: length, height: width)
                node.position = center
                node.blendMode = .add
                node.colorBlendFactor = 1
                node.zPosition = 1
                node.alpha = 0
                container.addChild(node)
                beams.append(Beam(node: node, spawn: spawn))
            }
        }
    }

    public func update(deltaTime: TimeInterval, elapsed: TimeInterval) {
        guard let context = reactionContext else { return }
        if isWindingDown, windDownElapsed == nil {
            windDownElapsed = elapsed
        }

        let envelopeAlpha = LasersEnvelope.alpha(elapsed: elapsed, windDownElapsed: windDownElapsed)
        let hue = LaserHue.hue(at: elapsed)
        let color = NSColor(hue: CGFloat(hue), saturation: Self.hueSaturation, brightness: Self.hueBrightness, alpha: 1)

        if let tint = ambientTintNode {
            tint.color = color
            tint.alpha = LasersParams.ambientTintAlpha * envelopeAlpha
        }

        let pulse = context.reduceMotion ? 1 : LaserCoreMotion.pulseScale(elapsed: elapsed)

        if let halo = haloNode {
            halo.color = color
            halo.alpha = LasersParams.haloPeakAlpha * envelopeAlpha
            halo.setScale(pulse)
        }

        if let core = coreNode {
            core.color = color
            core.alpha = envelopeAlpha
            core.setScale(pulse)
        }

        for cloud in fogClouds {
            let offset = context.reduceMotion
                ? .zero
                : LaserFogMotion.offset(elapsed: elapsed, spawn: cloud.spawn, size: size)
            cloud.node.position = CGPoint(x: cloud.baseX + offset.x, y: cloud.baseY + offset.y)
            cloud.node.color = color
            cloud.node.alpha = cloud.spawn.alpha * envelopeAlpha
        }

        for beam in beams {
            beam.node.zRotation = LaserBeamMotion.angle(elapsed: elapsed, spawn: beam.spawn)
            let flicker = LaserBeamMotion.flicker(elapsed: elapsed, spawn: beam.spawn)
            beam.node.color = color
            beam.node.alpha = beam.spawn.alpha * flicker * envelopeAlpha
        }

        if isWindingDown, let windDownElapsed, LasersEnvelope.isComplete(elapsed: elapsed, windDownElapsed: windDownElapsed) {
            cleanUpAndFinish(context: context)
        }
    }

    public func windDown() {
        guard !isWindingDown else { return }
        isWindingDown = true
    }

    private func cleanUpAndFinish(context: ReactionContext) {
        ambientTintNode?.removeFromParent()
        ambientTintNode = nil
        haloNode?.removeFromParent()
        haloNode = nil
        coreNode?.removeFromParent()
        coreNode = nil
        for cloud in fogClouds { cloud.node.removeFromParent() }
        fogClouds.removeAll()
        for beam in beams { beam.node.removeFromParent() }
        beams.removeAll()
        context.finish()
    }

    /// Fraction-of-canvas lobe layouts (center x, center y, radius, peak alpha) for the three
    /// lumpy cloud variants. A handful of small, varied-alpha bumps clustered around a bigger
    /// core lobe reads as turbulent puff structure — a single smooth gradient (the earlier
    /// version) read as a featureless disc instead.
    private static let fogLobeLayouts: [[(CGFloat, CGFloat, CGFloat, CGFloat)]] = [
        [
            (0.5, 0.52, 0.42, 0.55),
            (0.3, 0.62, 0.26, 0.42),
            (0.68, 0.4, 0.24, 0.4),
            (0.4, 0.28, 0.2, 0.35),
            (0.74, 0.62, 0.17, 0.3),
            (0.18, 0.38, 0.16, 0.28),
            (0.56, 0.72, 0.15, 0.3),
        ],
        [
            (0.42, 0.48, 0.4, 0.55),
            (0.66, 0.55, 0.3, 0.45),
            (0.22, 0.5, 0.22, 0.38),
            (0.5, 0.72, 0.2, 0.32),
            (0.78, 0.32, 0.17, 0.3),
            (0.34, 0.24, 0.16, 0.28),
            (0.6, 0.26, 0.14, 0.26),
        ],
        [
            (0.54, 0.44, 0.38, 0.55),
            (0.32, 0.34, 0.24, 0.42),
            (0.7, 0.6, 0.26, 0.4),
            (0.24, 0.64, 0.18, 0.32),
            (0.46, 0.74, 0.17, 0.3),
            (0.76, 0.3, 0.15, 0.28),
            (0.14, 0.46, 0.14, 0.26),
            (0.58, 0.2, 0.13, 0.24),
        ],
    ]

    /// A lumpy, irregular blob for one of the three cloud variants — several overlapping,
    /// varied-alpha radial lobes baked once and reused (scaled + hue-tinted per cloud via
    /// `colorBlendFactor`) so volumetric fog never needs per-cloud or per-hue texture generation.
    private func makeFogTexture(variant: Int, context: ReactionContext) -> SKTexture {
        let textureSize = CGSize(width: 300, height: 300)
        let layout = Self.fogLobeLayouts[variant % Self.fogLobeLayouts.count]
        return context.textures.texture(key: "lasers-fog-\(variant)", size: textureSize) { cgContext, canvasSize in
            for (xFraction, yFraction, radiusFraction, alpha) in layout {
                let lobeCenter = CGPoint(x: canvasSize.width * xFraction, y: canvasSize.height * yFraction)
                let radius = canvasSize.width * radiusFraction
                let colors = [NSColor.white.withAlphaComponent(alpha).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray
                guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { continue }
                cgContext.drawRadialGradient(gradient, startCenter: lobeCenter, startRadius: 0, endCenter: lobeCenter, endRadius: radius, options: [])
            }
        }
    }

    /// The inner hot disc: a plateau gradient that holds near-full white alpha through most of
    /// its radius before falling off in the outer band, so it reads as a genuinely overexposed
    /// disc rather than a soft dot that's merely bright at its exact center.
    private func makeCoreHotTexture(context: ReactionContext) -> SKTexture {
        let textureSize = CGSize(width: 256, height: 256)
        return context.textures.texture(key: "lasers-core-hot", size: textureSize) { cgContext, canvasSize in
            let colors = [
                NSColor.white.withAlphaComponent(1.0).cgColor,
                NSColor.white.withAlphaComponent(1.0).cgColor,
                NSColor.white.withAlphaComponent(0.85).cgColor,
                NSColor.white.withAlphaComponent(0).cgColor,
            ] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.45, 0.75, 1]) else { return }
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            cgContext.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: canvasSize.width / 2, options: [])
        }
    }

    /// A soft cone anchored at its own left-center — narrow where it meets the core, flaring
    /// wider toward the tip, with zero alpha at every boundary (including the core-facing edge)
    /// so it has no hard edge to catch the eye. A single `CGGradient` can't express a tapering
    /// width, so this bakes the envelope per-pixel into a small bitmap once and caches it.
    private func makeBeamTexture(context: ReactionContext) -> SKTexture {
        let width = 256
        let height = 64
        let textureSize = CGSize(width: width, height: height)
        return context.textures.texture(key: "lasers-beam", size: textureSize) { cgContext, canvasSize in
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            for x in 0..<width {
                let alongT = Double(x) / Double(width - 1)
                // Fades in fast near the core (no hard start edge), holds, then fades out well
                // before the tip so the beam dissolves into fog rather than stopping abruptly.
                let fadeIn = Easing.smoothstep(min(alongT / 0.12, 1))
                let fadeOut = 1 - Easing.smoothstep(max((alongT - 0.55) / 0.45, 0))
                let alongFade = fadeIn * fadeOut
                let halfWidthFraction = 0.16 + 0.34 * alongT
                let halfWidthPixels = halfWidthFraction * Double(height)
                for y in 0..<height {
                    let acrossDistance = abs(Double(y) - Double(height) / 2)
                    let acrossT = halfWidthPixels > 0 ? min(acrossDistance / halfWidthPixels, 1) : 1
                    let acrossFade = 1 - Easing.smoothstep(acrossT)
                    let alpha = UInt8(max(0, min(255, (alongFade * acrossFade) * 255)))
                    let index = (y * width + x) * 4
                    // Premultiplied-alpha white: R=G=B=A so the un-premultiplied color stays
                    // pure white at every alpha level.
                    pixels[index] = alpha
                    pixels[index + 1] = alpha
                    pixels[index + 2] = alpha
                    pixels[index + 3] = alpha
                }
            }
            guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return }
            guard let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            ) else { return }
            cgContext.draw(image, in: CGRect(origin: .zero, size: canvasSize))
        }
    }
}
