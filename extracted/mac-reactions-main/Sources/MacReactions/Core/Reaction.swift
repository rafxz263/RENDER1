/// Identifies a reaction effect. Built-in reactions are exposed as static members below;
/// custom effects register their own `Reaction` values with `ReactionRegistry`.
public struct Reaction: Hashable, Sendable {
    public let id: String

    public init(id: String) {
        self.id = id
    }
}

extension Reaction {
    public static let confetti = Reaction(id: "confetti")
    public static let balloons = Reaction(id: "balloons")
    public static let fireworks = Reaction(id: "fireworks")
    public static let rain = Reaction(id: "rain")
    public static let lasers = Reaction(id: "lasers")
    public static let hearts = Reaction(id: "hearts")
    public static let thumbsUp = Reaction(id: "thumbsUp")
    public static let thumbsDown = Reaction(id: "thumbsDown")
}
