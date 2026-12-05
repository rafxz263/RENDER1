import Testing
import Foundation
import SpriteKit
@testable import MacReactions

/// `.serialized` because every test in this suite mutates `FakeReactionEffect`'s shared statics
/// (`defaultDuration`, `lastCreatedInstance`) — safe under Swift Testing's default parallelism
/// only if these can't interleave with each other.
@MainActor
@Suite("ReactionScene lifecycle", .serialized)
struct ReactionSceneLifecycleTests {
    @Test("begin() constructs and starts the effect exactly once")
    func beginCalledOnce() {
        FakeReactionEffect.defaultDuration = 10
        let reaction = Reaction(id: "lifecycle-begin-\(UUID().uuidString)")
        ReactionRegistry.shared.register(FakeReactionEffect.self, for: reaction)

        let scene = ReactionScene(size: CGSize(width: 300, height: 300))
        scene.begin(token: ReactionToken(), reaction: reaction, configuration: .init()) {}

        let fake = FakeReactionEffect.lastCreatedInstance
        #expect(fake?.beginCallCount == 1)
        #expect(fake?.lastContainer?.children.isEmpty == false)
    }

    @Test("windDown fires once elapsed reaches the configured duration, not before")
    func windDownFiresAtDuration() throws {
        FakeReactionEffect.defaultDuration = 1
        let reaction = Reaction(id: "lifecycle-winddown-\(UUID().uuidString)")
        ReactionRegistry.shared.register(FakeReactionEffect.self, for: reaction)

        let scene = ReactionScene(size: CGSize(width: 300, height: 300))
        scene.begin(token: ReactionToken(), reaction: reaction, configuration: .init(duration: 1)) {}
        let fake = try #require(FakeReactionEffect.lastCreatedInstance)

        scene.advance(by: 0.5)
        #expect(fake.windDownCallCount == 0)

        scene.advance(by: 0.6)
        #expect(fake.windDownCallCount == 1)

        // Further advancing shouldn't call windDown again.
        scene.advance(by: 1.0)
        #expect(fake.windDownCallCount == 1)
    }

    @Test("Completion fires promptly when the effect calls finish() during windDown")
    func completionFiresOnFinish() throws {
        FakeReactionEffect.defaultDuration = 1
        let reaction = Reaction(id: "lifecycle-finish-\(UUID().uuidString)")
        ReactionRegistry.shared.register(FakeReactionEffect.self, for: reaction)

        let scene = ReactionScene(size: CGSize(width: 300, height: 300))
        var finished = false
        scene.begin(token: ReactionToken(), reaction: reaction, configuration: .init(duration: 1)) { finished = true }
        let fake = try #require(FakeReactionEffect.lastCreatedInstance)
        fake.callsFinishOnWindDown = true

        scene.advance(by: 1.1)
        #expect(finished)
    }

    @Test("Grace timeout force-finishes and fires completion when the effect never calls finish()")
    func graceTimeoutForcesCompletion() throws {
        FakeReactionEffect.defaultDuration = 1
        let reaction = Reaction(id: "lifecycle-grace-\(UUID().uuidString)")
        ReactionRegistry.shared.register(FakeReactionEffect.self, for: reaction)

        let scene = ReactionScene(size: CGSize(width: 300, height: 300))
        var finished = false
        scene.begin(token: ReactionToken(), reaction: reaction, configuration: .init(duration: 1)) { finished = true }
        let fake = try #require(FakeReactionEffect.lastCreatedInstance)
        fake.callsFinishOnWindDown = false

        // Duration (1s) + grace window (8s) + a margin, in coarse steps.
        for _ in 0..<20 {
            scene.advance(by: 0.5)
        }

        #expect(fake.windDownCallCount == 1)
        #expect(finished)
    }

    @Test("stop() triggers a graceful windDown rather than an abrupt removal")
    func stopTriggersWindDown() throws {
        FakeReactionEffect.defaultDuration = 10
        let reaction = Reaction(id: "lifecycle-stop-\(UUID().uuidString)")
        ReactionRegistry.shared.register(FakeReactionEffect.self, for: reaction)

        let scene = ReactionScene(size: CGSize(width: 300, height: 300))
        let token = ReactionToken()
        var finished = false
        scene.begin(token: token, reaction: reaction, configuration: .init()) { finished = true }
        let fake = try #require(FakeReactionEffect.lastCreatedInstance)
        fake.callsFinishOnWindDown = true

        scene.stop(token: token)
        #expect(fake.windDownCallCount == 1)
        #expect(finished)

        // Stopping again should be a no-op, not a second windDown call.
        scene.stop(token: token)
        #expect(fake.windDownCallCount == 1)
    }

    @Test("An unregistered reaction finishes immediately without constructing an effect")
    func unregisteredReactionFinishesImmediately() {
        let reaction = Reaction(id: "lifecycle-unregistered-\(UUID().uuidString)")
        let scene = ReactionScene(size: CGSize(width: 300, height: 300))
        var finished = false
        scene.begin(token: ReactionToken(), reaction: reaction, configuration: .init()) { finished = true }
        #expect(finished)
    }

    @Test("Run clocks hold still while the scene is paused, and resume with a one-frame delta")
    func pausedSceneDoesNotAdvanceRunClocks() throws {
        FakeReactionEffect.defaultDuration = 1
        let reaction = Reaction(id: "lifecycle-paused-\(UUID().uuidString)")
        ReactionRegistry.shared.register(FakeReactionEffect.self, for: reaction)

        let scene = ReactionScene(size: CGSize(width: 300, height: 300))
        scene.begin(token: ReactionToken(), reaction: reaction, configuration: .init(duration: 1)) {}
        let fake = try #require(FakeReactionEffect.lastCreatedInstance)

        // Drive through the real SpriteKit entry point, not advance(by:), because the bug this
        // covers lives there: SpriteKit keeps calling update(_:) while isPaused is true.
        scene.update(0)
        scene.update(0.5)
        #expect(fake.windDownCallCount == 0)

        scene.isPaused = true
        scene.update(3.5)
        scene.update(6.5)
        #expect(fake.windDownCallCount == 0, "paused frames must not advance the run clock past its duration")

        scene.isPaused = false
        // 6.5 → 6.6 is one 0.1s frame; cumulative unpaused time is 0.6s, still short of the 1s duration.
        scene.update(6.6)
        #expect(fake.windDownCallCount == 0, "resume delta must span one frame, not the whole pause")

        scene.update(7.1)
        #expect(fake.windDownCallCount == 1)
    }
}
