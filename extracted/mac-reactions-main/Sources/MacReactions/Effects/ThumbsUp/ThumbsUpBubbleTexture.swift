import SpriteKit

/// Renders the soap-bubble glass sphere that sits behind the 👍 glyph: a barely-there grey
/// radial fill, an iridescent soap-film rim, and a small squashed specular highlight upper-left.
/// Core Graphics rather than an `SKShapeNode` stack so the whole bubble is cached as a single
/// texture per diameter via `TextureFactory`. The same texture (at a smaller diameter) doubles
/// as the trailing satellite bubbles.
@MainActor
enum ThumbsUpBubbleTexture {
    static func make(diameter: CGFloat, textures: TextureFactory) -> SKTexture {
        let size = CGSize(width: diameter, height: diameter)
        return textures.texture(key: "thumbsUpBubble-\(diameter)", size: size) { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)

            context.saveGState()
            context.addEllipse(in: rect)
            context.clip()
            if let fill = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [NSColor(white: 0.95, alpha: 0.10).cgColor, NSColor(white: 0.85, alpha: 0.02).cgColor] as CFArray,
                locations: [0, 1]
            ) {
                // Offset above center so the fill reads as lit from the same upper-left corner as
                // the specular highlight, rather than a flat evenly-lit disc.
                context.drawRadialGradient(
                    fill,
                    startCenter: CGPoint(x: size.width * 0.5, y: size.height * 0.58),
                    startRadius: 0,
                    endCenter: center,
                    endRadius: size.width * 0.58,
                    options: []
                )
            }
            context.restoreGState()

            // Iridescent soap-film fringe: low-alpha color arcs, offset to different quadrants so
            // the tint reads as a shifting reflection rather than a uniform colored ring. Drawn
            // wider than and underneath the crisp white rim so the color only peeks at its edges.
            // `.screen` never darkens the fill it sits over, matching how a real film's fringe
            // only ever brightens/tints, never shadows.
            let rimRadius = size.width * 0.5 - size.width * 0.014
            context.saveGState()
            context.setBlendMode(.screen)
            context.setLineWidth(max(size.width * 0.05, 1.5))
            context.setStrokeColor(NSColor(srgbRed: 0.55, green: 0.95, blue: 0.85, alpha: 0.28).cgColor)
            context.addArc(center: center, radius: rimRadius, startAngle: .pi * 0.55, endAngle: .pi * 1.15, clockwise: false)
            context.strokePath()
            context.setStrokeColor(NSColor(srgbRed: 0.95, green: 0.6, blue: 0.95, alpha: 0.22).cgColor)
            context.addArc(center: center, radius: rimRadius, startAngle: -.pi * 0.35, endAngle: .pi * 0.15, clockwise: false)
            context.strokePath()
            context.restoreGState()

            context.setStrokeColor(NSColor(white: 1.0, alpha: 0.75).cgColor)
            context.setLineWidth(max(size.width * 0.025, 1))
            context.strokeEllipse(in: rect.insetBy(dx: size.width * 0.014, dy: size.width * 0.014))

            // Tucked into the upper-left corner of the glass, clear of the glyph's bounding box
            // (which now runs to ~65% of the bubble diameter, centered) — a tight catch-light
            // reading as a reflection on the glass, not a smudge sitting on the icon itself.
            context.saveGState()
            let highlightCenter = CGPoint(x: size.width * 0.20, y: size.height * 0.85)
            context.translateBy(x: highlightCenter.x, y: highlightCenter.y)
            // Squash the radial gradient into an ellipse so the highlight reads as a curved
            // reflection on the sphere's surface rather than a perfectly round hotspot.
            context.scaleBy(x: 1, y: 0.5)
            if let highlight = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [NSColor(white: 1.0, alpha: 0.85).cgColor, NSColor(white: 1.0, alpha: 0).cgColor] as CFArray,
                locations: [0, 1]
            ) {
                context.drawRadialGradient(highlight, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: size.width * 0.11, options: [])
            }
            context.restoreGState()
        }
    }
}
