import Testing
@testable import MacReactions

@Suite("RandomSource")
struct RandomSourceTests {
    @Test("Same seed produces the same sequence")
    func deterministicSequence() {
        let a = RandomSource(seed: 42)
        let b = RandomSource(seed: 42)
        let sequenceA = (0..<50).map { _ in a.nextUInt64() }
        let sequenceB = (0..<50).map { _ in b.nextUInt64() }
        #expect(sequenceA == sequenceB)
    }

    @Test("Different seeds produce different sequences")
    func divergesAcrossSeeds() {
        let a = RandomSource(seed: 1)
        let b = RandomSource(seed: 2)
        #expect(a.nextUInt64() != b.nextUInt64())
    }

    @Test("double(in:) stays within the requested range")
    func doubleWithinRange() {
        let source = RandomSource(seed: 7)
        for _ in 0..<200 {
            let value = source.double(in: -5...5)
            #expect(value >= -5 && value <= 5)
        }
    }

    @Test("int(in:) stays within the inclusive bounds and can hit both ends")
    func intWithinRange() {
        let source = RandomSource(seed: 7)
        var seenValues: Set<Int> = []
        for _ in 0..<500 {
            let value = source.int(in: 0...9)
            #expect(value >= 0 && value <= 9)
            seenValues.insert(value)
        }
        #expect(seenValues.contains(0))
        #expect(seenValues.contains(9))
    }

    @Test("pick(_:) returns nil for an empty collection and a member otherwise")
    func pickBehaviour() {
        let source = RandomSource(seed: 3)
        let empty: [Int] = []
        #expect(source.pick(empty) == nil)

        let items = [1, 2, 3, 4, 5]
        for _ in 0..<50 {
            guard let picked = source.pick(items) else {
                Issue.record("pick(_:) returned nil for a non-empty collection")
                continue
            }
            #expect(items.contains(picked))
        }
    }
}
