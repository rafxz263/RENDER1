import AppKit
import SpriteKit
import os

/// Owns one transparent, click-through effect window per display so reactions can play over the
/// whole screen — the menu-bar-app use case, where there may be no app window at all.
///
/// Windows are created lazily for a play and torn down once nothing is running (unless
/// `keepWarm` was requested via `ReactionCenter.prepareScreenOverlay()`). Display changes while
/// idle rebuild immediately; changes mid-play are deferred to the next teardown so a running
/// effect's windows aren't yanked out from under it.
@MainActor
final class ScreenReactionOverlay {
    private static let logger = Logger(subsystem: "com.gordonbeeming.MacReactions", category: "ScreenReactionOverlay")

    /// Injected so multi-screen behavior is testable without real displays. The default reads
    /// `NSScreen.screens` at call time.
    private let framesProvider: () -> [CGRect]

    private var windows: [NSWindow] = []
    private(set) var scenes: [ReactionScene] = []
    var keepWarm = false
    private var screensChangedWhileActive = false
    // nonisolated(unsafe) so the nonisolated deinit can invalidate it; the timer is only ever
    // created and mutated on the main actor, so this is safe in practice.
    private nonisolated(unsafe) var driveTimer: Timer?
    private var lastDriveTime: CFTimeInterval?
    // nonisolated(unsafe) so the nonisolated deinit can remove it; NotificationCenter's
    // removeObserver is documented thread-safe, which is what makes this safe in practice.
    private nonisolated(unsafe) var screenObserver: NSObjectProtocol?

    init(framesProvider: @escaping () -> [CGRect] = { NSScreen.screens.map(\.frame) }) {
        self.framesProvider = framesProvider
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenParametersChanged() }
        }
    }

    deinit {
        driveTimer?.invalidate()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    var hasWindows: Bool { !windows.isEmpty }

    /// Creates (or refreshes, when idle) one effect window per display. Returns the scenes a
    /// play should begin on — empty when there are no displays (headless CI).
    @discardableResult
    func ensureWindows(activeRuns: Bool) -> [ReactionScene] {
        if hasWindows {
            // A stale layout is only safe to rebuild when nothing is rendering into it.
            if screensChangedWhileActive, !activeRuns {
                closeWindows()
            } else {
                // A warm overlay's driver was stopped by idled() after the last play — restart
                // it so these reused scenes keep advancing. No-op if it's already running.
                startDriving()
                return scenes
            }
        }

        let frames = framesProvider()
        guard !frames.isEmpty else {
            Self.logger.warning("No displays available; screen reactions will complete immediately.")
            return []
        }

        for frame in frames {
            let scene = ReactionScene(size: frame.size)
            let skView = SKView(frame: CGRect(origin: .zero, size: frame.size))
            skView.allowsTransparency = true
            skView.autoresizingMask = [.width, .height]
            skView.presentScene(scene)
            // Every screen scene is driven by the shared timer below, not by its own SKView's
            // render callbacks: per-display render loops aren't guaranteed to tick (an occluded
            // or sleeping display can stop rendering entirely), and a play's completion counts
            // on EVERY scene finishing. One central clock also keeps all displays in lockstep.
            // Must come after presentScene — presenting resets the paused state.
            scene.isPaused = true

            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            window.contentView = skView
            window.orderFrontRegardless()

            windows.append(window)
            scenes.append(scene)
        }
        screensChangedWhileActive = false
        startDriving()
        return scenes
    }

    private func startDriving() {
        guard driveTimer == nil else { return }
        lastDriveTime = nil
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.driveTick() }
        }
        // .common keeps effects animating while menus are open — the menu-bar trigger case runs
        // its first frames while the status item menu is still tracking.
        RunLoop.main.add(timer, forMode: .common)
        driveTimer = timer
    }

    private func stopDriving() {
        driveTimer?.invalidate()
        driveTimer = nil
        lastDriveTime = nil
    }

    private func driveTick() {
        let now = CACurrentMediaTime()
        defer { lastDriveTime = now }
        guard let last = lastDriveTime else { return }
        // Clamp so a stalled main thread produces slow motion rather than a visual teleport.
        let delta = min(now - last, 0.1)
        for scene in scenes {
            scene.advance(by: delta)
        }
    }

    /// Called by `ReactionCenter` when the last screen play finishes.
    func idled() {
        guard !keepWarm else {
            // A warm overlay still wants fresh geometry once it's safe to rebuild, and can stop
            // burning timer ticks until the next play calls ensureWindows.
            if screensChangedWhileActive {
                closeWindows()
                ensureWindows(activeRuns: false)
            }
            stopDriving()
            return
        }
        closeWindows()
    }

    private func screenParametersChanged() {
        screensChangedWhileActive = true
    }

    private func closeWindows() {
        stopDriving()
        for window in windows {
            window.orderOut(nil)
            window.contentView = nil
        }
        windows = []
        scenes = []
        screensChangedWhileActive = false
    }
}
