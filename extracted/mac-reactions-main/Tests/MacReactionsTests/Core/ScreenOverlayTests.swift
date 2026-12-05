import Testing
import Foundation
import AppKit
import SpriteKit
@testable import MacReactions

/// `.serialized` for the same reason as the lifecycle suite: tests that go through
/// `FakeReactionEffect` mutate its shared statics.
@MainActor
@Suite("Screen reaction overlay", .serialized)
struct ScreenOverlayTests {
    private static let twoScreens = [
        CGRect(x: 0, y: 0, width: 800, height: 600),
        CGRect(x: 800, y: 0, width: 1024, height: 768),
    ]

    @Test("ensureWindows creates one correctly-configured window per display frame")
    func windowConfiguration() {
        let overlay = ScreenReactionOverlay(framesProvider: { Self.twoScreens })
        let scenes = overlay.ensureWindows(activeRuns: false)

        #expect(scenes.count == 2)
        #expect(scenes[0].size == CGSize(width: 800, height: 600))
        #expect(scenes[1].size == CGSize(width: 1024, height: 768))

        let windows = NSApp.windows.filter { $0.contentView is SKView && $0.styleMask == .borderless }
        let overlayWindows = windows.filter { window in
            scenes.contains { ($0.view?.window) === window }
        }
        #expect(overlayWindows.count == 2)
        for window in overlayWindows {
            #expect(window.ignoresMouseEvents)
            #expect(!window.isOpaque)
            #expect(!window.hasShadow)
            #expect(window.level == .screenSaver)
            #expect(window.collectionBehavior.contains(.canJoinAllSpaces))
            #expect(window.collectionBehavior.contains(.stationary))
            #expect(window.backgroundColor == .clear)
        }
        overlay.idled()
    }

    @Test("ensureWindows is idempotent while windows exist")
    func idempotentEnsure() {
        let overlay = ScreenReactionOverlay(framesProvider: { Self.twoScreens })
        let first = overlay.ensureWindows(activeRuns: false)
        let second = overlay.ensureWindows(activeRuns: false)
        #expect(first.count == 2)
        #expect(second.count == 2)
        #expect(first[0] === second[0])
        overlay.idled()
    }

    @Test("idled tears windows down unless keepWarm is set")
    func teardownWhenIdle() {
        let overlay = ScreenReactionOverlay(framesProvider: { Self.twoScreens })
        overlay.ensureWindows(activeRuns: false)
        #expect(overlay.hasWindows)
        overlay.idled()
        #expect(!overlay.hasWindows)

        overlay.keepWarm = true
        overlay.ensureWindows(activeRuns: false)
        overlay.idled()
        #expect(overlay.hasWindows)
        overlay.keepWarm = false
        overlay.idled()
        #expect(!overlay.hasWindows)
    }

    @Test("A screen play begins the same run on every display and completes once after all finish")
    func screenPlayFansOutAndCompletesOnce() {
        FakeReactionEffect.defaultDuration = 1
        let reaction = Reaction(id: "screen-fanout-\(UUID().uuidString)")
        ReactionRegistry.shared.register(FakeReactionEffect.self, for: reaction)

        let center = ReactionCenter()
        center.screenFramesProvider = { Self.twoScreens }

        FakeReactionEffect.allInstances = []
        var completions = 0
        center.play(reaction, configuration: .init(duration: 1), on: .screen) { completions += 1 }

        #expect(center.activeReactions == [reaction])
        let scenes = center.screenOverlay?.scenes ?? []
        #expect(scenes.count == 2)
        #expect(FakeReactionEffect.allInstances.count == 2)
        for fake in FakeReactionEffect.allInstances {
            fake.callsFinishOnWindDown = true
        }

        // Finish the first screen: play must still be active, completion unfired.
        scenes[0].advance(by: 1.1)
        #expect(completions == 0)
        #expect(center.activeReactions == [reaction])

        scenes[1].advance(by: 1.1)
        #expect(completions == 1)
        #expect(center.activeReactions.isEmpty)
    }

    @Test("Zero displays: completion still fires, immediately")
    func zeroScreensCompletesImmediately() {
        let center = ReactionCenter()
        center.screenFramesProvider = { [] }
        var completed = false
        center.play(.confetti, on: .screen) { completed = true }
        #expect(completed)
        #expect(center.activeReactions.isEmpty)
    }

    @Test("All displays share one seed — identical runs")
    func sharedSeedAcrossScreens() {
        FakeReactionEffect.defaultDuration = 5
        let reaction = Reaction(id: "screen-seed-\(UUID().uuidString)")
        ReactionRegistry.shared.register(FakeReactionEffect.self, for: reaction)

        let center = ReactionCenter()
        center.screenFramesProvider = { Self.twoScreens }
        FakeReactionEffect.allInstances = []
        center.play(reaction, on: .screen)

        let draws = FakeReactionEffect.allInstances.map { fake in
            (0..<8).map { _ in fake.capturedContext?.random.double(in: 0...1) ?? -1 }
        }
        #expect(draws.count == 2)
        #expect(draws.first == draws.last)
        center.stopAll()
    }
}
