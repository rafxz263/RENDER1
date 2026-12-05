import Testing
@testable import MacReactions

@MainActor
@Suite("Built-in effect contract")
struct AllBuiltInEffectsContractTests {
    @Test(
        "Every registered built-in effect satisfies the ReactionEffect contract",
        arguments: [
            Reaction.confetti, .balloons, .fireworks, .rain, .lasers, .hearts, .thumbsUp, .thumbsDown,
        ]
    )
    func contract(reaction: Reaction) throws {
        BuiltInReactions.registerAll()
        let type = try #require(ReactionRegistry.shared.effectType(for: reaction))
        assertReactionEffectContract(type)
    }
}
