import SpriteKit

/// Recolors the system 👍 glyph from `EmojiTexture` to a near-pure-white glossy icon, matching
/// the reference recording — Apple's real reaction renders the glyph as the light source itself,
/// visibly hotter than the glass around it, not the full-color emoji. `EmojiTexture` only draws
/// the system glyph as-is, so this takes its alpha shape and refills it: draw the color glyph
/// once to establish the silhouette's alpha channel, then paint a near-white gradient on top with
/// `.sourceIn`, which only paints where that alpha is nonzero.
@MainActor
enum ThumbsUpGlyphTexture {
    /// Rendering the source glyph well above any expected on-screen size keeps the recolored
    /// result crisp even though the final sprite is scaled down to fit the bubble.
    private static let sourcePointSize: CGFloat = 200

    static func make(height: CGFloat, textures: TextureFactory) -> SKTexture {
        let source = EmojiTexture.make("👍", pointSize: sourcePointSize)
        let sourceSize = source.size()
        let aspect = sourceSize.height > 0 ? sourceSize.width / sourceSize.height : 1
        let targetSize = CGSize(width: height * aspect, height: height)

        return textures.texture(key: "thumbsUpGlyph-\(height)", size: targetSize) { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.saveGState()
            context.draw(source.cgImage(), in: rect)
            context.setBlendMode(.sourceIn)
            // Barely any falloff — this needs to read as near-pure-white and hotter than the
            // bubble's own translucent fill, not shaded like a glossy sticker.
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [NSColor(white: 1.0, alpha: 1.0).cgColor, NSColor(white: 0.97, alpha: 1.0).cgColor] as CFArray,
                locations: [0, 1]
            ) {
                context.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: size.width / 2, y: size.height),
                    end: CGPoint(x: size.width / 2, y: 0),
                    options: []
                )
            }
            context.restoreGState()
        }
    }
}
