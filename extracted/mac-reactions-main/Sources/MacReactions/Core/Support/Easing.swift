import Foundation

/// Pure easing curves shared by effects. Every function is `t: 0...1 -> 0...1` (or close to it —
/// `springOvershoot` deliberately overshoots past 1 before settling) so they're trivially unit
/// testable without any SpriteKit state.
public enum Easing {
    public static func easeInCubic(_ t: Double) -> Double {
        t * t * t
    }

    public static func easeOutCubic(_ t: Double) -> Double {
        1 - pow(1 - t, 3)
    }

    public static func easeInOutCubic(_ t: Double) -> Double {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    /// Overshoots past 1.0 before settling — useful for a "pop in" arrival.
    public static func springOvershoot(_ t: Double, overshoot: Double = 1.70158) -> Double {
        let c3 = overshoot + 1
        return 1 + c3 * pow(t - 1, 3) + overshoot * pow(t - 1, 2)
    }

    /// Classic smoothstep: clamps to `0...1` then eases both endpoints.
    public static func smoothstep(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x * x * (3 - 2 * x)
    }
}
