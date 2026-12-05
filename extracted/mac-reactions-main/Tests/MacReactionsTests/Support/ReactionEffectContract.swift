import Testing
import Foundation
import SpriteKit
@testable import MacReactions

/// Controllable fake used to test `ReactionScene`'s lifecycle in isolation from any real effect's
/// visual behaviour. Unlike a real effect, it doesn't call `context.finish()` on its own —
/// `callsFinishOnWindDown` decides whether it ever does, so tests can exercise both the normal
/// path and the grace-timeout path deliberately.
///
/// `ReactionScene.begin` constructs the effect instance internally via `effectType.init()`, so
/// tests can't hold a reference to "the" instance ahead of time — `lastCreatedInstance` is set
/// from `init()` so a test can grab it right after calling `begin`.
@MainActor
final class FakeReactionEffect: ReactionEffect {
    static var defaultDuration: TimeInterval = 1
    static var lastCreatedInstance: FakeReactionEffect?
    /// Every instance ever constructed, in creation order — lets multi-scene tests (one instance
    /// per screen) reach all of a play's instances, where `lastCreatedInstance` only gives one.
    static var allInstances: [FakeReactionEffect] = []

    private(set) var beginCallCount = 0
    private(set) var updateCallCount = 0
    private(set) var windDownCallCount = 0
    private(set) var lastContainer: SKNode?
    private(set) var capturedContext: ReactionContext?

    var callsFinishOnWindDown = false

    required init() {
        FakeReactionEffect.lastCreatedInstance = self
        FakeReactionEffect.allInstances.append(self)
    }

    func begin(in container: SKNode, size: CGSize, context: ReactionContext) {
        beginCallCount += 1
        lastContainer = container
        capturedContext = context
        container.addChild(SKNode())
    }

    func update(deltaTime: TimeInterval, elapsed: TimeInterval) {
        updateCallCount += 1
    }

    func windDown() {
        windDownCallCount += 1
        if callsFinishOnWindDown {
            capturedContext?.finish()
        }
    }
}

/// Exercises the contract every `ReactionEffect` conformer must satisfy, real or stub: `begin()`
/// adds at least one node, stepping through a full run doesn't crash, and `windDown()` leads to
/// `finish()` within the scene's grace window. Registers `type` into `ReactionRegistry.shared`
/// (the only registry `ReactionScene` ever resolves against) under a throwaway `Reaction` so
/// repeated calls across the suite never collide.
@MainActor
func assertReactionEffectContract(_ type: ReactionEffect.Type) {
    let standardNodeCount = runToCompletion(type, reduceMotion: false)
    #expect(standardNodeCount >= 1, "\(type): begin() should add at least one node")

    let reducedNodeCount = runToCompletion(type, reduceMotion: true)
    #expect(reducedNodeCount <= standardNodeCount, "\(type): reduceMotion should not spawn more nodes than a standard run")
}

@MainActor
private func runToCompletion(_ type: ReactionEffect.Type, reduceMotion: Bool) -> Int {
    let reaction = Reaction(id: "contract-\(UUID().uuidString)")
    ReactionRegistry.shared.register(type, for: reaction)

    let scene = ReactionScene(size: CGSize(width: 400, height: 400))
    var finished = false
    let configuration = ReactionConfiguration(reduceMotion: reduceMotion ? .alwaysReduce : .ignore, seed: 1)
    let duration = configuration.duration ?? type.defaultDuration

    scene.begin(token: ReactionToken(), reaction: reaction, configuration: configuration) {
        finished = true
    }

    var peakNodeCount = 0
    func recordPeak() {
        let count = scene.children.reduce(0) { $0 + $1.children.count }
        peakNodeCount = max(peakNodeCount, count)
    }
    recordPeak()

    // Step well past duration + the 8s grace window in coarse increments.
    let totalSteps = Int((duration + 9) / 0.05) + 1
    for _ in 0..<totalSteps {
        scene.advance(by: 0.05)
        recordPeak()
        if finished { break }
    }

    #expect(finished, "\(type) did not finish within its duration + grace window")
    return peakNodeCount
}
