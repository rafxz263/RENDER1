import AppKit

/// Per-play tuning. Values are validated at the point of assignment (not just at `init`), so
/// mutating a `var` configuration after construction is just as safe as constructing it fresh.
public struct ReactionConfiguration: Sendable {
    private var storedIntensity: Double

    /// Scales spawn counts/rates. Clamped to `0.25...2.0` on assignment.
    public var intensity: Double {
        get { storedIntensity }
        set { storedIntensity = Self.clampIntensity(newValue) }
    }

    /// Overrides the effect's `defaultDuration` spawn window. `nil` uses the effect's default.
    public var duration: TimeInterval?

    public var reduceMotion: ReduceMotionPolicy

    /// A fixed seed makes the play reproducible — same seed, same particle sequence. `nil` draws
    /// a random seed per play.
    public var seed: UInt64?

    public init(
        intensity: Double = 1.0,
        duration: TimeInterval? = nil,
        reduceMotion: ReduceMotionPolicy = .system,
        seed: UInt64? = nil
    ) {
        self.storedIntensity = Self.clampIntensity(intensity)
        self.duration = duration
        self.reduceMotion = reduceMotion
        self.seed = seed
    }

    private static func clampIntensity(_ value: Double) -> Double {
        min(max(value, 0.25), 2.0)
    }
}

/// How a play decides whether to run its reduced-motion variant.
public enum ReduceMotionPolicy: Sendable {
    /// Reads `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` at play time.
    case system
    case alwaysReduce
    case ignore

    @MainActor
    func resolved() -> Bool {
        switch self {
        case .system:
            return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        case .alwaysReduce:
            return true
        case .ignore:
            return false
        }
    }
}
