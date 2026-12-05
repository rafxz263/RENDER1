import Testing
import SpriteKit
@testable import MacReactions

@MainActor
private final class FakeRegistryEffect: ReactionEffect {
    static let defaultDuration: TimeInterval = 1
    required init() {}
    func begin(in container: SKNode, size: CGSize, context: ReactionContext) {}
    func update(deltaTime: TimeInterval, elapsed: TimeInterval) {}
    func windDown() {}
}

@MainActor
@Suite("ReactionRegistry")
struct ReactionRegistryTests {
    @Test("Registering and looking up an effect type succeeds")
    func registerAndLookup() {
        let registry = ReactionRegistry()
        registry.register(FakeRegistryEffect.self, for: .confetti)
        #expect(registry.effectType(for: .confetti) == FakeRegistryEffect.self)
    }

    @Test("Unregistered reactions return nil")
    func unregisteredLookupReturnsNil() {
        let registry = ReactionRegistry()
        #expect(registry.effectType(for: Reaction(id: "unknown")) == nil)
    }

    @Test("allRegistered reflects insertion order without duplicates")
    func allRegisteredTracksInsertionOrder() {
        let registry = ReactionRegistry()
        registry.register(FakeRegistryEffect.self, for: .confetti)
        registry.register(FakeRegistryEffect.self, for: .hearts)
        registry.register(FakeRegistryEffect.self, for: .confetti)
        #expect(registry.allRegistered == [.confetti, .hearts])
    }

    @Test("Apps can register a custom reaction type")
    func customRegistration() {
        let registry = ReactionRegistry()
        let custom = Reaction(id: "custom-app-effect")
        registry.register(FakeRegistryEffect.self, for: custom)
        #expect(registry.allRegistered.contains(custom))
        #expect(registry.effectType(for: custom) == FakeRegistryEffect.self)
    }

    @Test("BuiltInReactions.registerAll populates the shared registry with all 8 reactions")
    func builtInReactionsRegistersAll() {
        BuiltInReactions.registerAll()
        let expected: Set<Reaction> = [.confetti, .balloons, .fireworks, .rain, .lasers, .hearts, .thumbsUp, .thumbsDown]
        #expect(Set(ReactionRegistry.shared.allRegistered).isSuperset(of: expected))
        for reaction in expected {
            #expect(ReactionRegistry.shared.effectType(for: reaction) != nil)
        }
    }
}
