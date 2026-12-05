import SwiftUI
import SpriteKit
import AppKit

/// Where a reaction overlay renders relative to the view it's attached to.
public enum ReactionOverlayScope: Sendable {
    /// A click-through layer spanning the whole window's content view, so reactions render above
    /// every other view in the window regardless of SwiftUI's own z-order.
    case window
    /// A plain SwiftUI overlay clipped to the modified view's own bounds.
    case view
}

extension View {
    /// Installs the surface a `ReactionCenter` renders its plays onto. The surface is created
    /// lazily the first time `center` has an active reaction, and torn down again once nothing is
    /// playing — an idle overlay costs nothing.
    public func reactionOverlay(center: ReactionCenter = .shared, scope: ReactionOverlayScope = .window) -> some View {
        modifier(ReactionOverlayModifier(center: center, scope: scope))
    }
}

private struct ReactionOverlayModifier: ViewModifier {
    let center: ReactionCenter
    let scope: ReactionOverlayScope

    func body(content: Content) -> some View {
        content.overlay {
            if !center.activeReactions.isEmpty {
                switch scope {
                case .window:
                    WindowReactionHost(center: center)
                        .allowsHitTesting(false)
                case .view:
                    ReactionSurfaceView(center: center)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

/// `.view` scope: a SpriteKit surface hosted directly in the SwiftUI tree, clipped to its own
/// geometry.
private struct ReactionSurfaceView: View {
    let center: ReactionCenter
    @State private var scene: ReactionScene?

    var body: some View {
        GeometryReader { proxy in
            Group {
                if let scene {
                    SpriteView(scene: scene, options: [.allowsTransparency])
                        .onChange(of: proxy.size) { _, newSize in
                            scene.size = newSize
                        }
                } else {
                    Color.clear
                }
            }
            .onAppear {
                let newScene = ReactionScene(size: proxy.size)
                scene = newScene
                center.attach(newScene)
            }
            .onDisappear {
                if let scene { center.detach(scene) }
                scene = nil
            }
        }
        .clipped()
    }
}

/// `.window` scope: an invisible `NSViewRepresentable` anchor that, once it lands in a window,
/// installs a click-through `SKView` directly onto that window's content view — sized to the
/// full content frame and resizing with it — rather than participating in SwiftUI's own layout.
private struct WindowReactionHost: NSViewRepresentable {
    let center: ReactionCenter

    func makeNSView(context: Context) -> WindowAnchorView {
        WindowAnchorView(center: center)
    }

    func updateNSView(_ nsView: WindowAnchorView, context: Context) {}
}

@MainActor
private final class WindowAnchorView: NSView {
    private let center: ReactionCenter
    private var skView: ClickThroughSKView?
    private var scene: ReactionScene?

    init(center: ReactionCenter) {
        self.center = center
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("WindowAnchorView does not support archiving.")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installOverlayIfNeeded()
        } else {
            teardownOverlay()
        }
    }

    private func installOverlayIfNeeded() {
        guard skView == nil, let window, let contentView = window.contentView else { return }
        let newScene = ReactionScene(size: contentView.bounds.size)
        let newSKView = ClickThroughSKView(frame: contentView.bounds)
        newSKView.autoresizingMask = [.width, .height]
        newSKView.allowsTransparency = true
        newSKView.presentScene(newScene)
        contentView.addSubview(newSKView)
        skView = newSKView
        scene = newScene
        center.attach(newScene)
    }

    private func teardownOverlay() {
        if let scene { center.detach(scene) }
        skView?.removeFromSuperview()
        skView = nil
        scene = nil
    }
}

private final class ClickThroughSKView: SKView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
