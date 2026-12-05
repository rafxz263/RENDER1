import SpriteKit

/// A reusable `SKSpriteNode` pool for high-churn effects (confetti, sparks, raindrops) so
/// continuous emission doesn't allocate a new node every spawn.
@MainActor
public final class NodePool {
    private var available: [SKSpriteNode] = []
    private let makeNode: () -> SKSpriteNode

    public init(makeNode: @escaping () -> SKSpriteNode) {
        self.makeNode = makeNode
    }

    public func preWarm(count: Int) {
        available.reserveCapacity(available.count + count)
        for _ in 0..<count {
            let node = makeNode()
            node.isHidden = true
            available.append(node)
        }
    }

    public func acquire() -> SKSpriteNode {
        guard let node = available.popLast() else {
            return makeNode()
        }
        node.isHidden = false
        return node
    }

    public func release(_ node: SKSpriteNode) {
        node.removeAllActions()
        node.removeFromParent()
        node.isHidden = true
        available.append(node)
    }

    public var pooledCount: Int {
        available.count
    }
}
