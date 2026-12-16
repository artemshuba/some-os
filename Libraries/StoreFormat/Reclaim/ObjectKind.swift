/// What an object is in a store, which says what its links lead to.
enum ObjectKind: Equatable, Sendable {
    /// The root of one state: ``HeadsRoot``.
    case heads

    /// A node of the tree of collections.
    case collections

    /// A node of the tree of the collections' histories.
    case histories

    /// A node of one collection's history.
    case revisions

    /// A node of a revision's entries.
    case entries

    /// A large value: ``LargeValue``.
    case large

    /// A node of the tree of a large value's pieces.
    case chunks

    /// A piece of a large value. It has no links, so only a scrub reads it.
    case chunk

    /// A client's object.
    case value

    /// What the objects of `schema` are; nil when the store has none of it.
    init?(of schema: Schema) {
        switch schema {
        case HeadsRoot.schema: self = .heads
        case CollectionRow.schema: self = .collections
        case CollectionHistoryRow.schema: self = .histories
        case HistoryRow.schema: self = .revisions
        case EntryRow.schema: self = .entries
        case LargeValue.schema: self = .large
        case ChunkRow.schema: self = .chunks
        case LargeValue.chunkSchema: self = .chunk
        default:
            guard !schema.name.belongsToTheStore else {
                return nil
            }

            self = .value
        }
    }

    /// Whether it is a node of a tree.
    var isNode: Bool { self != .heads && self != .large && self != .chunk && self != .value }

    /// What `link` of an object of this kind leads to; `isLeaf` says which of a tree's nodes it is.
    func linked(by link: StoredLink, isLeaf: Bool) -> ObjectKind {
        switch self {
        case .heads: return .collections
        case .collections: return isLeaf ? .entries : .collections
        case .histories: return isLeaf ? .revisions : .histories
        case .revisions: return isLeaf ? .entries : .revisions
        case .entries: return isLeaf ? (link.isLargeValue ? .large : .value) : .entries
        case .large: return .chunks
        case .chunks: return isLeaf ? .chunk : .chunks
        case .chunk: return .chunk
        case .value: return .value
        }
    }
}
