import SpriteKit
import os

/// The SpriteKit engine that actually runs plays. `ReactionCenter` drives one of these once an
/// overlay is attached, but the type is public and its lifecycle methods are too: it's a
/// perfectly usable low-level engine on its own (the QA harness in `ReactionsDemo` uses it
/// directly, for example, to get frame-accurate pause/step control that the high-level
/// `ReactionCenter` API doesn't expose).
///
/// Multiple plays run concurrently, each in its own container node, so "confetti twice" is two
/// independent runs rather than one that resets.
@MainActor
public final class ReactionScene: SKScene {
    /// Scales every run's `deltaTime` before it reaches the effect's `update(deltaTime:elapsed:)`.
    /// 1.0 is real-time; the demo app's speed picker drives this directly.
    public var playbackSpeed: Double = 1.0

    /// If an effect never calls `context.finish()` after `windDown()`, the scene force-removes it
    /// this long after wind-down began and logs a warning — a safety net against effects that are
    /// buggy or simply forget, so a single bad effect can't leak nodes forever.
    private static let graceTimeout: TimeInterval = 8

    private static let logger = Logger(subsystem: "com.gordonbeeming.MacReactions", category: "ReactionScene")

    private struct RunState {
        let reaction: Reaction
        let effect: ReactionEffect
        let container: SKNode
        let duration: TimeInterval
        let onFinish: @MainActor () -> Void
        var elapsed: TimeInterval = 0
        var windDownElapsed: TimeInterval?
    }

    private var runs: [ReactionToken: RunState] = [:]
    private var lastUpdateTime: TimeInterval?

    public override init(size: CGSize) {
        super.init(size: size)
        commonInit()
    }

    public required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        commonInit()
    }

    private func commonInit() {
        backgroundColor = .clear
        scaleMode = .resizeFill
    }

    /// Starts a new run for `token`. `onFinish` is called exactly once, either when the effect
    /// calls `context.finish()` after `windDown()`, or when the grace timeout forces cleanup.
    public func begin(
        token: ReactionToken,
        reaction: Reaction,
        configuration: ReactionConfiguration,
        onFinish: @escaping @MainActor () -> Void
    ) {
        guard let effectType = ReactionRegistry.shared.effectType(for: reaction) else {
            Self.logger.warning("No effect registered for reaction '\(reaction.id, privacy: .public)'; skipping play.")
            onFinish()
            return
        }

        let effect = effectType.init()
        let container = SKNode()
        addChild(container)

        let seed = configuration.seed ?? UInt64.random(in: UInt64.min...UInt64.max)
        let context = ReactionContext(
            intensity: configuration.intensity,
            reduceMotion: configuration.reduceMotion.resolved(),
            random: RandomSource(seed: seed),
            textures: TextureFactory.shared,
            onFinish: { [weak self] in self?.markFinished(token: token) }
        )

        let duration = configuration.duration ?? effectType.defaultDuration
        runs[token] = RunState(reaction: reaction, effect: effect, container: container, duration: duration, onFinish: onFinish)

        effect.begin(in: container, size: size, context: context)
    }

    /// The scaled time a run has been playing, or `nil` once it has finished (or never began).
    /// This is the run's authoritative clock — external drivers that need to act at a specific
    /// point in an effect (like the QA harness's pause-and-capture) must read this rather than
    /// keep their own parallel timer, which inevitably drifts from SpriteKit's frame timestamps.
    public func elapsed(forToken token: ReactionToken) -> TimeInterval? {
        runs[token]?.elapsed
    }

    /// Gracefully winds a single run down early — the effect still gets to finish whatever's in
    /// flight rather than being yanked off screen.
    public func stop(token: ReactionToken) {
        beginWindDown(for: token)
    }

    public func stopAll() {
        for token in Array(runs.keys) {
            beginWindDown(for: token)
        }
    }

    /// Advances every active run's clock by `deltaTime` (pre-scale; `playbackSpeed` is applied
    /// here). Public so external drivers — tests and the QA harness's deterministic capture
    /// mode — can step the engine themselves: set `isPaused = true` (which stops the render
    /// loop's own clock via `update(_:)`) and call this in fixed quanta. Rendering still works
    /// while paused, so `SKView.texture(from:)` snapshots stepped states exactly.
    public func advance(by rawDeltaTime: TimeInterval) {
        guard rawDeltaTime > 0, !runs.isEmpty else { return }
        let deltaTime = rawDeltaTime * playbackSpeed
        for token in Array(runs.keys) {
            stepRun(token: token, deltaTime: deltaTime)
        }
    }

    public override func update(_ currentTime: TimeInterval) {
        // SpriteKit keeps calling update(_:) while `isPaused` is true — isPaused only halts
        // action/physics processing — so without this guard the manual run clocks would keep
        // advancing through a pause (the QA harness's pause-and-capture flow exposed this as
        // effects finishing early during batched multi-pause runs). The deferred assignment
        // still runs while paused, which is what keeps the first post-resume delta one frame
        // long instead of spanning the whole pause.
        defer { lastUpdateTime = currentTime }
        guard !isPaused, let last = lastUpdateTime else { return }
        advance(by: currentTime - last)
    }

    private func beginWindDown(for token: ReactionToken) {
        guard var run = runs[token], run.windDownElapsed == nil else { return }
        run.windDownElapsed = run.elapsed
        runs[token] = run
        run.effect.windDown()
    }

    private func stepRun(token: ReactionToken, deltaTime: TimeInterval) {
        guard var run = runs[token] else { return }
        run.elapsed += deltaTime
        runs[token] = run

        if run.windDownElapsed == nil, run.elapsed >= run.duration {
            run.windDownElapsed = run.elapsed
            runs[token] = run
            run.effect.windDown()
        }

        run.effect.update(deltaTime: deltaTime, elapsed: run.elapsed)

        if let windDownElapsed = run.windDownElapsed, run.elapsed - windDownElapsed >= Self.graceTimeout {
            Self.logger.warning("Reaction '\(run.reaction.id, privacy: .public)' did not call finish() within the grace window; forcing cleanup.")
            markFinished(token: token)
        }
    }

    private func markFinished(token: ReactionToken) {
        guard let run = runs[token] else { return }
        runs[token] = nil
        run.container.removeFromParent()
        run.onFinish()
    }
}
