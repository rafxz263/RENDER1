/// Maps `Reaction` identifiers to the `ReactionEffect` type that implements them. `ReactionScene`
/// always resolves plays against `ReactionRegistry.shared`; the `init()` below exists so tests
/// (and anything else that wants an isolated registry) aren't forced to share that global state.
@MainActor
public final class ReactionRegistry {
    /// The shared registry comes pre-populated with the 8 built-ins so every lookup path —
    /// `ReactionCenter` or a directly-driven `ReactionScene` — resolves them without any caller
    /// having to remember a registration step. Apps that register their own effect for a built-in
    /// `Reaction` always do so after this initializer, so a custom registration is never clobbered.
    public static let shared: ReactionRegistry = {
        let registry = ReactionRegistry()
        BuiltInReactions.registerAll(into: registry)
        return registry
    }()

    private var types: [Reaction: ReactionEffect.Type] = [:]
    private var insertionOrder: [Reaction] = []

    public init() {}

    /// Registers `type` for `reaction`, overwriting any previous registration. Apps can call this
    /// to add their own effects alongside (or instead of) the built-ins.
    public func register(_ type: ReactionEffect.Type, for reaction: Reaction) {
        if types[reaction] == nil {
            insertionOrder.append(reaction)
        }
        types[reaction] = type
    }

    func effectType(for reaction: Reaction) -> ReactionEffect.Type? {
        types[reaction]
    }

    /// All currently registered reactions, in the order they were first registered. Demo apps
    /// use this to enumerate buttons without hardcoding the built-in list.
    public var allRegistered: [Reaction] {
        insertionOrder
    }
}
