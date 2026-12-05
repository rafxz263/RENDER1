import AppKit
import SpriteKit

/// Renders an emoji (or any short string) to an `SKTexture` at a given point size, for effects
/// that composite system emoji glyphs (thumbs up/down, and similar) instead of hand-drawn shapes.
@MainActor
public enum EmojiTexture {
    public static func make(_ string: String, pointSize: CGFloat) -> SKTexture {
        let attributedString = NSAttributedString(
            string: string,
            attributes: [.font: NSFont.systemFont(ofSize: pointSize)]
        )
        let measured = attributedString.size()
        let size = CGSize(width: max(measured.width, 1).rounded(.up), height: max(measured.height, 1).rounded(.up))

        let image = NSImage(size: size, flipped: false) { _ in
            attributedString.draw(at: .zero)
            return true
        }
        let texture = SKTexture(image: image)
        texture.filteringMode = .linear
        return texture
    }
}
