/// Registers the 8 built-in reactions. `ReactionRegistry.shared` calls this while constructing
/// itself, so built-ins are always resolvable; registration is idempotent so calling it again is
/// harmless.
@MainActor
public enum BuiltInReactions {
    public static func registerAll(into registry: ReactionRegistry = .shared) {
        registry.register(ConfettiEffect.self, for: .confetti)
        registry.register(BalloonsEffect.self, for: .balloons)
        registry.register(FireworksEffect.self, for: .fireworks)
        registry.register(RainEffect.self, for: .rain)
        registry.register(LasersEffect.self, for: .lasers)
        registry.register(HeartsEffect.self, for: .hearts)
        registry.register(ThumbsUpEffect.self, for: .thumbsUp)
        registry.register(ThumbsDownEffect.self, for: .thumbsDown)
    }
}
