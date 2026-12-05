import SpriteKit

/// A single reaction's simulation and rendering. Instances are created fresh per-play by
/// `ReactionScene`, driven entirely through this protocol's lifecycle:
/// `begin` → repeated `update` → `windDown` → the effect calls `context.finish()` when its
/// last node has cleared.
@MainActor
public protocol ReactionEffect: AnyObject {
    init()

    /// The spawn window before `windDown()` is invoked. Any wind-down tail (particles finishing
    /// their own animation) happens after this and is not included here.
    static var defaultDuration: TimeInterval { get }

    /// Called once. `container` is an empty node already parented into the scene; `size` is the
    /// scene's current size in points with (0, 0) at the bottom-left.
    func begin(in container: SKNode, size: CGSize, context: ReactionContext)

    /// Called every frame while the effect is active. `deltaTime` is already scaled by the
    /// engine's playback speed; `elapsed` is the time since `begin` was called, in that same
    /// scaled time base.
    func update(deltaTime: TimeInterval, elapsed: TimeInterval)

    /// Stop spawning new particles and let anything already in flight finish naturally, then
    /// call `context.finish()`. Called either when `defaultDuration` (or a configured override)
    /// elapses, or when the play is stopped early via `ReactionCenter.stop(_:)`.
    func windDown()
}

/// Per-play state and services handed to a `ReactionEffect`. Effects must route all randomness
/// through `random` so plays are reproducible under a fixed seed.
@MainActor
public final class ReactionContext {
    /// Configured intensity, already clamped to `0.25...2.0`. Effects use this to scale spawn
    /// counts and rates.
    public let intensity: Double

    /// Whether this play should use its reduced-motion variant. Effects receive this flag
    /// directly and must never read the system Reduce Motion setting themselves — that keeps
    /// the decision testable and lets callers override it via `ReactionConfiguration`.
    public let reduceMotion: Bool

    public let random: RandomSource
    public let textures: TextureFactory

    private let onFinish: () -> Void
    private var hasFinished = false

    init(intensity: Double, reduceMotion: Bool, random: RandomSource, textures: TextureFactory, onFinish: @escaping () -> Void) {
        self.intensity = intensity
        self.reduceMotion = reduceMotion
        self.random = random
        self.textures = textures
        self.onFinish = onFinish
    }

    /// Signals that this play has fully wound down (no nodes left, no more animation). Safe to
    /// call more than once — only the first call has an effect.
    public func finish() {
        guard !hasFinished else { return }
        hasFinished = true
        onFinish()
    }
}
