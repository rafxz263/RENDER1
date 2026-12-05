import SpriteKit

/// Runtime Core Graphics texture generation with caching, so effects never need bundled image
/// assets. `ReactionContext.textures` is `TextureFactory.shared`.
@MainActor
public final class TextureFactory {
    public static let shared = TextureFactory()

    private var cache: [String: SKTexture] = [:]

    public init() {}

    /// Generic primitive: renders `draw` into a `size`-sized Core Graphics context, caching the
    /// result under `key`. Effect authors building bespoke shapes should use this directly rather
    /// than generating an `SKTexture` by hand — it gets the caching for free.
    public func texture(key: String, size: CGSize, draw: @escaping (CGContext, CGSize) -> Void) -> SKTexture {
        if let cached = cache[key] {
            return cached
        }
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(context, rect.size)
            return true
        }
        let texture = SKTexture(image: image)
        texture.filteringMode = .linear
        cache[key] = texture
        return texture
    }

    public func roundedRect(size: CGSize, color: NSColor, cornerRadius: CGFloat) -> SKTexture {
        let key = "roundedRect-\(quantized(size.width))x\(quantized(size.height))-\(colorKey(color))-r\(quantized(cornerRadius))"
        return texture(key: key, size: size) { context, size in
            let path = CGPath(
                roundedRect: CGRect(origin: .zero, size: size),
                cornerWidth: cornerRadius,
                cornerHeight: cornerRadius,
                transform: nil
            )
            context.addPath(path)
            context.setFillColor(color.cgColor)
            context.fillPath()
        }
    }

    public func ellipse(size: CGSize, color: NSColor) -> SKTexture {
        let key = "ellipse-\(quantized(size.width))x\(quantized(size.height))-\(colorKey(color))"
        return texture(key: key, size: size) { context, size in
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: CGRect(origin: .zero, size: size))
        }
    }

    /// A soft radial glow, opaque `color` at the center fading to fully transparent at the edge.
    public func radialGlow(diameter: CGFloat, color: NSColor) -> SKTexture {
        let key = "glow-\(quantized(diameter))-\(colorKey(color))"
        return texture(key: key, size: CGSize(width: diameter, height: diameter)) { context, size in
            let colors = [color.withAlphaComponent(0.9).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else {
                return
            }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            context.drawRadialGradient(
                gradient,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: size.width / 2,
                options: []
            )
        }
    }

    private func colorKey(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.deviceRGB) else { return color.description }
        return "\(Int(rgb.redComponent * 255)),\(Int(rgb.greenComponent * 255)),\(Int(rgb.blueComponent * 255)),\(Int(rgb.alphaComponent * 255))"
    }

    /// Rounds a dimension to the nearest whole point before it goes into a cache key. Several
    /// effects (confetti pieces in particular) draw sizes from a continuous random distribution,
    /// so caching on the raw float would grow one entry per spawn forever; collapsing to whole
    /// points caps the cache to the size range's point-count and is visually indistinguishable.
    private func quantized(_ value: CGFloat) -> Int {
        Int(value.rounded())
    }
}
