import CoreGraphics

/// Seedable PRNG (SplitMix64) that every effect must route its randomness through, so a play
/// with a fixed `ReactionConfiguration.seed` produces an identical particle sequence every time.
/// A class (not a struct) because `ReactionContext.random` is a `let` reference shared by value
/// across a whole play's lifetime, while the generator itself needs to mutate as it's drawn from.
public final class RandomSource {
    private var state: UInt64

    public init(seed: UInt64) {
        // SplitMix64 misbehaves on a zero state (it would emit zero forever); nudge it off zero.
        self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    public convenience init() {
        self.init(seed: UInt64.random(in: UInt64.min...UInt64.max))
    }

    @discardableResult
    public func nextUInt64() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    public func double(in range: ClosedRange<Double> = 0...1) -> Double {
        let fraction = Double(nextUInt64() >> 11) * (1.0 / Double(1 << 53))
        return range.lowerBound + fraction * (range.upperBound - range.lowerBound)
    }

    public func cgFloat(in range: ClosedRange<CGFloat>) -> CGFloat {
        CGFloat(double(in: Double(range.lowerBound)...Double(range.upperBound)))
    }

    public func int(in range: ClosedRange<Int>) -> Int {
        let upperExclusive = Double(range.upperBound) + 1
        let value = double(in: Double(range.lowerBound)..<upperExclusive)
        return Int(value.rounded(.down))
    }

    public func bool(probability: Double = 0.5) -> Bool {
        double() < probability
    }

    public func pick<T>(_ items: [T]) -> T? {
        guard !items.isEmpty else { return nil }
        return items[int(in: 0...(items.count - 1))]
    }
}

extension RandomSource {
    fileprivate func double(in range: Range<Double>) -> Double {
        double(in: range.lowerBound...(range.upperBound.nextDown))
    }
}
