import AppKit
import SpriteKit
import SwiftUI
import MacReactions

@MainActor
final class DemoAppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var statusItem: NSStatusItem?

    /// `--probe <effectID>`: plays the effect programmatically shortly after launch and prints
    /// what actually happened (overlay installed? effect completed?), so the full button →
    /// ReactionCenter → .reactionOverlay() pipeline can be exercised without clicking the UI.
    /// With `--probe-screen`, the play goes to `.screen` instead of the window overlay.
    var probeEffectID: String?
    var probeUsesScreen = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        setlinebuf(stdout)
        let hostingView = NSHostingView(rootView: DemoControlsView().reactionOverlay())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "MacReactions Demo"
        window.contentView = hostingView
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        print("WINDOW_ID=\(window.windowNumber)")

        installStatusItem()

        if let probeEffectID {
            runProbe(effectID: probeEffectID)
        }
    }

    /// The menu-bar-app story: every reaction one click away, playing over the whole screen,
    /// even with the demo window closed.
    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "🎉"

        let menu = NSMenu()
        for reaction in ReactionRegistry.shared.allRegistered {
            let menuItem = NSMenuItem(title: reaction.id, action: #selector(playFromMenu(_:)), keyEquivalent: "")
            menuItem.target = self
            menuItem.representedObject = reaction.id
            menu.addItem(menuItem)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit ReactionsDemo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        item.menu = menu
        statusItem = item
    }

    @objc private func playFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        ReactionCenter.shared.play(Reaction(id: id), on: .screen)
    }

    private func runProbe(effectID: String) {
        func skViewCount(in view: NSView) -> Int {
            var count = view is SKView ? 1 : 0
            for subview in view.subviews {
                count += skViewCount(in: subview)
            }
            return count
        }

        let destination: ReactionDestination = probeUsesScreen ? .screen : .attachedOverlay
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            print("PROBE_PLAY id=\(effectID) destination=\(self?.probeUsesScreen == true ? "screen" : "attachedOverlay")")
            if self?.probeUsesScreen == true {
                let effectWindows = NSApp.windows.filter { $0.styleMask == .borderless && $0.ignoresMouseEvents }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    let count = NSApp.windows.filter { $0.styleMask == .borderless && $0.ignoresMouseEvents }.count
                    print("PROBE_SCREEN_WINDOWS count=\(count) displays=\(NSScreen.screens.count) preexisting=\(effectWindows.count)")
                }
            }
            ReactionCenter.shared.play(Reaction(id: effectID), on: destination) {
                print("PROBE_COMPLETED")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                let active = ReactionCenter.shared.activeReactions.map(\.id)
                let skViews = (self?.window?.contentView).map(skViewCount(in:)) ?? -1
                print("PROBE_STATE active=\(active) skviews=\(skViews)")
                if let contentView = self?.window?.contentView {
                    let order = contentView.subviews.enumerated()
                        .map { "\($0): \(type(of: $1))" }
                        .joined(separator: " | ")
                    print("PROBE_SUBVIEWS \(order)")
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
                print("PROBE_TIMEOUT — completion never fired")
                exit(1)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
