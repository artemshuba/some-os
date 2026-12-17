/// The retained graph contains metadata only. Each publication gets a fresh identity for damage tracking.
public struct LayerScene {
    /// Transaction refusals leave both the live graph and its output history intact.
    public enum Refusal: Error, Equatable {
        /// A layer, parent or image belongs to a different grant.
        case foreign
        /// A generation expired, or a required layer is missing.
        case stale
        /// A slot or the tree depth exceeds its budget.
        case limit
        /// Both edits addressed the same slot.
        case duplicate
        /// The client has yet to supply its first complete image.
        case missingContent
        /// A chain of parents fails to reach a root.
        case cycle
        /// A placement is invalid or cannot be inverted.
        case geometry
    }

    /// A previous output holds this identity as long as it needs to detect changes.
    final class Revision {}

    private struct Slot {
        var generation: UInt32 = 1
        var layer: Layer?
    }

    /// Capacity is partitioned so one client cannot exhaust another's slots.
    public static let capacity = 6

    /// Counts the root.
    public static let maximumDepth = 4

    /// Flattened, parent-first drawing order.
    private(set) var drawing: [PlacedLayer] = []

    /// Identity of the latest successful publication by each owner.
    private(set) var revisions = [Revision(), Revision()]

    private var slots = [Slot](repeating: Slot(), count: 2 * capacity)
    private var hasImage = [false, false]

    public init() {}

    /// Only the owner can inspect a live placement, including the generation used for animation.
    public func placement(_ id: LayerID, by owner: LayerID.Owner) throws(Refusal) -> Layer {
        let i = try index(of: id, by: owner)
        guard let layer = slots[i].layer else { throw .stale }
        return layer
    }

    /// The caller obtains the owner from the channel and supplies a checked image on replacement.
    public mutating func commit(
        _ transaction: LayerTransaction, by owner: LayerID.Owner, replacingImage: Bool = false
    ) throws(Refusal) {
        var next = self
        if replacingImage { next.hasImage[owner.rawValue] = true }
        try next.change(transaction.first, by: owner)

        if let second = transaction.second {
            guard second.id.slot != transaction.first.id.slot else { throw .duplicate }
            try next.change(second, by: owner)
        }

        try next.resolve()
        next.revisions[owner.rawValue] = Revision()
        self = next
    }

    /// End the grant. All parent and image references are confined to its slots.
    public mutating func disconnect(_ owner: LayerID.Owner) {
        for index in slots.indices where index / Self.capacity == owner.rawValue && slots[index].layer != nil {
            slots[index].layer = nil
            slots[index].generation &+= 1
        }

        // Removing earlier roots shifts indices even in the surviving client's subtree.
        // Grants cannot share edges, so removing one preserves every other graph invariant.
        guard (try? resolve()) != nil else {
            preconditionFailure("disconnect invalidated an independent layer graph")
        }

        hasImage[owner.rawValue] = false
        revisions[owner.rawValue] = Revision()
    }

    private func index(of id: LayerID, by owner: LayerID.Owner) throws(Refusal) -> Int {
        guard id.owner == owner else { throw .foreign }
        guard (0..<Self.capacity).contains(id.slot) else { throw .limit }

        let index = owner.rawValue * Self.capacity + id.slot
        guard id.generation != 0, id.generation == slots[index].generation else { throw .stale }

        return index
    }

    private mutating func change(_ change: LayerTransaction.Change, by owner: LayerID.Owner) throws(Refusal) {
        let index = try index(of: change.id, by: owner)

        if let layer = change.layer {
            if let content = layer.content {
                guard content == owner else { throw .foreign }
                guard hasImage[owner.rawValue] else { throw .missingContent }
            }

            slots[index].layer = layer
        } else {
            guard slots[index].layer != nil else { throw .stale }

            slots[index].layer = nil
            slots[index].generation &+= 1
        }
    }

    /// Resolve all references before walking any edges. Unreachable nodes form or depend on cycles.
    private mutating func resolve() throws(Refusal) {
        var children = [[Int]](repeating: [], count: slots.count + 1)
        var count = 0

        for i in slots.indices {
            guard let layer = slots[i].layer else { continue }
            var parent = slots.count

            if let id = layer.parent {
                parent = try index(of: id, by: i < Self.capacity ? .back : .front)
                guard slots[parent].layer != nil else { throw .stale }
            }

            children[parent].append(i)
            count += 1
        }

        for i in children.indices {
            children[i].sort { a, b in
                let left = slots[a].layer?.order ?? 0
                let right = slots[b].layer?.order ?? 0
                return left == right ? a < b : left < right
            }
        }

        var result: [PlacedLayer] = []
        var stack: [(Int, Int?)] = children[slots.count].reversed().map { ($0, nil) }

        while let (i, parent) = stack.popLast() {
            guard let layer = slots[i].layer else { throw .stale }
            let placed = try PlacedLayer(
                layer, owner: i < Self.capacity ? .back : .front, parent: parent, ancestors: result)
            let index = result.count
            result.append(placed)

            for child in children[i].reversed() {
                stack.append((child, index))
            }
        }

        guard result.count == count else { throw .cycle }
        drawing = result
    }
}
