import Testing
@testable import MacReactions

@Suite("ReactionConfiguration")
struct ReactionConfigurationTests {
    @Test("Intensity clamps to 0.25...2.0 at construction")
    func intensityClampsAtInit() {
        #expect(ReactionConfiguration(intensity: 0.0).intensity == 0.25)
        #expect(ReactionConfiguration(intensity: 10).intensity == 2.0)
        #expect(ReactionConfiguration(intensity: 1.5).intensity == 1.5)
    }

    @Test("Intensity clamps to 0.25...2.0 on later assignment")
    func intensityClampsOnAssignment() {
        var configuration = ReactionConfiguration()
        configuration.intensity = -3
        #expect(configuration.intensity == 0.25)
        configuration.intensity = 99
        #expect(configuration.intensity == 2.0)
        configuration.intensity = 0.8
        #expect(configuration.intensity == 0.8)
    }

    @Test("Default configuration values")
    func defaults() {
        let configuration = ReactionConfiguration()
        #expect(configuration.intensity == 1.0)
        #expect(configuration.duration == nil)
        #expect(configuration.seed == nil)
    }
}

@MainActor
@Suite("ReduceMotionPolicy")
struct ReduceMotionPolicyTests {
    @Test("alwaysReduce always resolves true, regardless of the system setting")
    func alwaysReduceResolvesTrue() {
        #expect(ReduceMotionPolicy.alwaysReduce.resolved() == true)
    }

    @Test("ignore always resolves false, regardless of the system setting")
    func ignoreResolvesFalse() {
        #expect(ReduceMotionPolicy.ignore.resolved() == false)
    }
}
