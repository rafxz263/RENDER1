import Testing
@testable import MacReactions

@Suite("Easing")
struct EasingTests {
    @Test("Cubic eases start at 0 and end at 1")
    func cubicEndpoints() {
        #expect(Easing.easeInCubic(0) == 0)
        #expect(Easing.easeInCubic(1) == 1)
        #expect(Easing.easeOutCubic(0) == 0)
        #expect(Easing.easeOutCubic(1) == 1)
        #expect(Easing.easeInOutCubic(0) == 0)
        #expect(Easing.easeInOutCubic(1) == 1)
    }

    @Test("easeInCubic is monotonically increasing across 0...1")
    func easeInMonotonic() {
        var previous = Easing.easeInCubic(0)
        for step in 1...10 {
            let t = Double(step) / 10
            let value = Easing.easeInCubic(t)
            #expect(value >= previous)
            previous = value
        }
    }

    @Test("easeOutCubic is monotonically increasing across 0...1")
    func easeOutMonotonic() {
        var previous = Easing.easeOutCubic(0)
        for step in 1...10 {
            let t = Double(step) / 10
            let value = Easing.easeOutCubic(t)
            #expect(value >= previous)
            previous = value
        }
    }

    @Test("smoothstep clamps outside 0...1 and is monotonic within it")
    func smoothstepClampsAndProgresses() {
        #expect(Easing.smoothstep(-1) == 0)
        #expect(Easing.smoothstep(2) == 1)
        #expect(Easing.smoothstep(0) == 0)
        #expect(Easing.smoothstep(1) == 1)

        var previous = Easing.smoothstep(0)
        for step in 1...10 {
            let t = Double(step) / 10
            let value = Easing.smoothstep(t)
            #expect(value >= previous)
            previous = value
        }
    }

    @Test("springOvershoot starts at 0 and settles at 1")
    func springOvershootEndpoints() {
        // The cubic formula accumulates floating-point error even at t=0, so compare with a
        // tolerance rather than exact equality.
        #expect(abs(Easing.springOvershoot(0)) < 0.0001)
        #expect(abs(Easing.springOvershoot(1) - 1) < 0.0001)
    }
}
