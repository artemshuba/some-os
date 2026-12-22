/// The first bytes of every publication: what the publisher is asked for.
///
/// Every integer has its least significant byte first. `Tools/site-format.py` writes the same fields: change
/// both or neither, and the magic with them.
struct PublicationHead {
    /// What a publication starts with. No request of HTTP does, so a page that has a browser send one to the
    /// publisher's port publishes nothing.
    static let magic = "SITEPUB1"

    /// The bytes of the head: the magic, the action, the number of files and the length of their list, then
    /// the revision expected and the one to go back to.
    static let byteCount = 31

    /// What stands where a revision is not given. No collection comes to it.
    private static var noRevision: UInt64 { .max }

    /// What to do.
    let action: PublicationAction

    /// How many files the list has.
    let fileCount: Int

    /// How many bytes the list takes.
    let listByteCount: Int

    /// The revision the site must be at; nil when any will do.
    let expected: UInt64?

    /// The revision to go back to; nil for the one before the newest.
    let target: UInt64?

    /// The head in `bytes`, ``byteCount`` of them; nil when they are none, or give what their action does not
    /// take.
    init?(_ bytes: [UInt8]) {
        var reader = ByteReader(bytes)

        guard let magic = reader.readBytes(Self.magic.utf8.count), magic.elementsEqual(Self.magic.utf8),
            let code: UInt8 = reader.readInteger(), let action = PublicationAction(rawValue: code),
            let fileCount: UInt16 = reader.readInteger(), let listByteCount: UInt32 = reader.readInteger(),
            let expected: UInt64 = reader.readInteger(), let target: UInt64 = reader.readInteger()
        else {
            return nil
        }

        self.action = action
        self.fileCount = Int(fileCount)
        self.listByteCount = Int(listByteCount)
        self.expected = expected == Self.noRevision ? nil : expected
        self.target = target == Self.noRevision ? nil : target

        let hasList = fileCount > 0 || listByteCount > 0

        switch action {
        case .publish:
            guard self.target == nil else { return nil }
        case .rollBack:
            guard !hasList else { return nil }
        case .state:
            guard !hasList, self.expected == nil, self.target == nil else { return nil }
        }
    }
}
