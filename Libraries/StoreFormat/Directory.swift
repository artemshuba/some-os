/// Names and the objects they stand for, in the order of the names, each once.
///
/// In an object its names lie in the payload and its objects among the links, in the same order.
public struct Directory: Equatable, Sendable {
    /// The most entries: each is a link of the object that holds the directory.
    public static var maximumEntryCount: Int { ObjectHeader.maximumLinkCount }

    /// The entries, in the order of their names.
    public private(set) var entries: [DirectoryEntry] = []

    /// A directory with no entry.
    public init() {}

    /// The directory of every name and link left in `decoder`.
    ///
    /// - Throws: ``ObjectError/damaged`` when a name is none, or they are out of order or repeated.
    init(from decoder: inout ObjectDecoder) throws(ObjectError) {
        entries.reserveCapacity(decoder.remainingLinkCount)

        while decoder.remainingLinkCount > 0 {
            let entry = DirectoryEntry(name: try decoder.readName(), digest: try decoder.readLinkDigest())

            if let last = entries.last, last.name >= entry.name {
                throw .damaged
            }

            entries.append(entry)
        }
    }

    /// The object `name` stands for; nil when there is no such entry. Setting it adds, replaces or
    /// removes the entry.
    public subscript(name: StoreName) -> Digest? {
        get {
            entries.first { $0.name == name }?.digest
        }
        set {
            let place = entries.firstIndex { $0.name >= name } ?? entries.count

            if place < entries.count && entries[place].name == name {
                entries.remove(at: place)
            }

            if let newValue {
                entries.insert(DirectoryEntry(name: name, digest: newValue), at: place)
            }
        }
    }

    /// Writes the names and links to `encoder`.
    func encode(into encoder: inout ObjectEncoder) {
        for entry in entries {
            encoder.write(entry.name)
            encoder.write(link: entry.digest)
        }
    }
}
