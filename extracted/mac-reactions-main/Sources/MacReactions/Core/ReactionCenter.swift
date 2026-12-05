import Observation
import Foundation
import AppKit

/// Where a play renders.
public enum ReactionDestination: Sendable {
    /// The overlay a view installed with `.reactionOverlay()` — effects stay inside that window
    /// (or view). This is the default.
    case attachedOverlay
    /// Transparent, click-through windows covering every display — effects play over the whole
    /// screen, above other apps. Works from windowless apps (menu bar extras); the windows are
    /// created on demand and removed when nothing is playing.
    case screen
}

/// Identifies one call to `ReactionCenter.play(_:)`. Plays are additive — playing the same
/// reaction twice hands back two distinct tokens for two independent runs.
public struct ReactionToken: Hashable, Sendable {
    private let id: UUID

    public init() {
        id = UUID()
    }
}

/// The public entry point for triggering reactions. A view opts in with `.reactionOverlay()`;
/// from anywhere else in the app, `ReactionCenter.shared.play(.confetti)` fires it.
///
/// The overlay that actually renders plays is created lazily — nothing SpriteKit-related exists
/// until the first play, and it's torn down again once `activeReactions` goes empty — so
/// `ReactionCenter` itself has to hold plays that arrive before an overlay has attached (the very
/// first play always races the overlay's own SwiftUI mount) and flush them in once one shows up.
@MainActor
@Observable
public final class ReactionCenter {
    public static let shared = ReactionCenter()

    public private(set) var activeReactions: [Reaction] = []

    /// Applied to the attached engine immediately, and to any engine that attaches later. Lets
    /// the demo's speed picker work regardless of whether an overlay happens to be mounted yet.
    public var playbackSpeed: Double = 1.0 {
        didSet {
            engine?.playbackSpeed = playbackSpeed
            for scene in screenOverlay?.scenes ?? [] {
                scene.playbackSpeed = playbackSpeed
            }
        }
    }

    private struct PendingPlay {
        let reaction: Reaction
        let configuration: ReactionConfiguration
        let completion: (@MainActor () -> Void)?
    }

    private struct ScreenPlay {
        let reaction: Reaction
        var remainingScenes: Int
        let completion: (@MainActor () -> Void)?
    }

    private var order: [ReactionToken] = []
    private var pending: [ReactionToken: PendingPlay] = [:]
    private var dispatched: Set<ReactionToken> = []
    private weak var engine: ReactionScene?

    private var screenPlays: [ReactionToken: ScreenPlay] = [:]
    private(set) var screenOverlay: ScreenReactionOverlay?
    /// Injected display enumeration for tests; production uses the ScreenReactionOverlay default.
    var screenFramesProvider: (() -> [CGRect])?

    public init() {}

    @discardableResult
    public func play(
        _ reaction: Reaction,
        configuration: ReactionConfiguration = .init(),
        on destination: ReactionDestination = .attachedOverlay,
        completion: (@MainActor () -> Void)? = nil
    ) -> ReactionToken {
        switch destination {
        case .attachedOverlay:
            let token = ReactionToken()
            order.append(token)
            pending[token] = PendingPlay(reaction: reaction, configuration: configuration, completion: completion)
            activeReactions.append(reaction)
            dispatchIfPossible(token: token)
            return token
        case .screen:
            return playOnScreens(reaction, configuration: configuration, completion: completion)
        }
    }

    /// Creates the per-display effect windows ahead of time and keeps them alive between plays.
    /// Never required — a `.screen` play creates them on demand — but useful when the first
    /// play's window setup should not happen on the celebration frame itself.
    public func prepareScreenOverlay() {
        let overlay = resolvedScreenOverlay()
        overlay.keepWarm = true
        overlay.ensureWindows(activeRuns: !screenPlays.isEmpty)
    }

    public func stop(_ token: ReactionToken) {
        if screenPlays[token] != nil {
            for scene in screenOverlay?.scenes ?? [] {
                scene.stop(token: token)
            }
        } else if dispatched.contains(token) {
            engine?.stop(token: token)
        } else {
            finish(token: token)
        }
    }

    public func stopAll() {
        engine?.stopAll()
        let undispatched = order.filter { !dispatched.contains($0) }
        for token in undispatched {
            finish(token: token)
        }
        for scene in screenOverlay?.scenes ?? [] {
            scene.stopAll()
        }
    }

    private func playOnScreens(
        _ reaction: Reaction,
        configuration: ReactionConfiguration,
        completion: (@MainActor () -> Void)?
    ) -> ReactionToken {
        let token = ReactionToken()
        let overlay = resolvedScreenOverlay()
        let scenes = overlay.ensureWindows(activeRuns: !screenPlays.isEmpty)

        guard !scenes.isEmpty else {
            // Headless environment (or all displays disconnected): honor the contract that
            // completion always fires, just immediately.
            completion?()
            return token
        }

        // One seed shared across every display so all screens show the identical run.
        var sharedConfiguration = configuration
        sharedConfiguration.seed = configuration.seed ?? UInt64.random(in: UInt64.min...UInt64.max)

        screenPlays[token] = ScreenPlay(reaction: reaction, remainingScenes: scenes.count, completion: completion)
        activeReactions.append(reaction)

        for scene in scenes {
            scene.playbackSpeed = playbackSpeed
            scene.begin(token: token, reaction: reaction, configuration: sharedConfiguration) { [weak self] in
                self?.screenSceneFinished(token: token)
            }
        }
        return token
    }

    private func resolvedScreenOverlay() -> ScreenReactionOverlay {
        if let screenOverlay {
            return screenOverlay
        }
        let overlay = screenFramesProvider.map { ScreenReactionOverlay(framesProvider: $0) } ?? ScreenReactionOverlay()
        screenOverlay = overlay
        return overlay
    }

    private func screenSceneFinished(token: ReactionToken) {
        guard var play = screenPlays[token] else { return }
        play.remainingScenes -= 1
        guard play.remainingScenes <= 0 else {
            screenPlays[token] = play
            return
        }
        screenPlays[token] = nil
        if let index = activeReactions.firstIndex(of: play.reaction) {
            activeReactions.remove(at: index)
        }
        if screenPlays.isEmpty {
            screenOverlay?.idled()
        }
        play.completion?()
    }

    func attach(_ scene: ReactionScene) {
        engine = scene
        scene.playbackSpeed = playbackSpeed
        let undispatched = order.filter { !dispatched.contains($0) }
        for token in undispatched {
            dispatchIfPossible(token: token)
        }
    }

    func detach(_ scene: ReactionScene) {
        guard engine === scene else { return }
        engine = nil
        // The scene that hosted these runs is gone and will never call their onFinish closures,
        // so finish them here rather than leaving pending/activeReactions/completions stuck
        // until the next attach (which only redispatches runs that never started).
        let orphaned = order.filter { dispatched.contains($0) }
        for token in orphaned {
            finish(token: token)
        }
    }

    private func dispatchIfPossible(token: ReactionToken) {
        guard let engine, let play = pending[token] else { return }
        dispatched.insert(token)
        engine.begin(token: token, reaction: play.reaction, configuration: play.configuration) { [weak self] in
            self?.finish(token: token)
        }
    }

    private func finish(token: ReactionToken) {
        guard let play = pending.removeValue(forKey: token) else { return }
        dispatched.remove(token)
        order.removeAll { $0 == token }
        if let index = activeReactions.firstIndex(of: play.reaction) {
            activeReactions.remove(at: index)
        }
        play.completion?()
    }
}
