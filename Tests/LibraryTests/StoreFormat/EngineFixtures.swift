import Testing

@testable import StoreFormat

extension SimulatedDisk {
    /// Where the tests' extents start on the disks they would lie on, which their marks say.
    static let firstBlock = 256

    /// A blank disk of `blockCount` blocks that bears the mark of a new extent.
    static func marked(blockCount: Int, manner: Manner = .faithful) -> SimulatedDisk {
        var blocks = SimulatedBlocks(count: blockCount)
        blocks[FreshMark.block] = Self.block {
            FreshMark(firstBlock: firstBlock, blockCount: blockCount).store(into: &$0)
        }
        return SimulatedDisk(blocks, manner: manner)
    }

    /// The bytes of a block that `store` filled.
    static func block(_ store: (inout MutableSpan<UInt8>) -> Void) -> [UInt8] {
        var bytes = SimulatedBlocks.blank
        var span = bytes.mutableSpan
        store(&span)
        return bytes
    }

    /// A superblock of a store whose format has version `version`: what every version starts with, its
    /// SHA-256 after it, and nothing that this one knows.
    static func superblock(ofVersion version: UInt32) -> [UInt8] {
        block { bytes in
            for (index, byte) in "SWOSSTO1".utf8.enumerated() {
                bytes[index] = byte
            }

            bytes.storeLittleEndian(version, at: 8)
            bytes.storeLittleEndian(3 as UInt64, at: 16)
            SHA256.digest(of: bytes.span.extracting(0..<64)).store(into: &bytes, at: 64)
        }
    }

    /// Opens the store on the disk, or makes one when the disk bears its mark.
    func openEngine(
        provision: StoreProvision = .fresh(firstBlock: firstBlock),
        keepsCopiesTogether: Bool = false
    ) async throws(StoreFailure) -> StoreEngine<SimulatedMedium> {
        try await StoreEngine.open(
            SimulatedMedium(disk: self), provision: provision, keepsCopiesTogether: keepsCopiesTogether)
    }
}

extension StoreEngine where Medium == SimulatedMedium {
    /// The blocks of `value`'s object, with room for its seal.
    static func buffer<Value: StoredValue>(of value: Value) throws(StoreFailure) -> SimulatedMedium.Buffer {
        do throws(ObjectError) {
            return buffer(of: try ObjectContents(encoding: value))
        } catch {
            throw .refused(error)
        }
    }

    /// The blocks of the object `contents`, with room for its seal.
    static func buffer(of contents: ObjectContents) -> SimulatedMedium.Buffer {
        let blockCount = contents.header.blockCount
        var bytes = [UInt8](repeating: 0, count: blockCount * StoreGeometry.blockByteCount)
        var span = bytes.mutableSpan
        contents.store(into: &span)
        return SimulatedMedium.Buffer(bytes: bytes)
    }

    /// Writes `document`, whose origin must be among `known`, and returns the link to it.
    mutating func put(
        _ document: SampleDocument,
        knowing known: [StoredLink] = []
    ) async throws(StoreFailure) -> StoredLink {
        var shown = KnownObjects(limit: 8)
        #expect(shown.admit(known) == true)
        return try await put(try ClientObject(try Self.buffer(of: document)), knowing: shown).link
    }

    /// Commits `edits`, however many, to the collection `name`, onto `entries`.
    mutating func commit(
        _ edits: [TreeEdit<EntryRow>],
        onto entries: StoredLink?,
        of name: StoreName,
        keepsHistory: Bool = true
    ) async throws(StoreFailure) -> CollectionRow {
        var changes = EntryEdits(limit: edits.count)

        for edit in edits {
            switch edit {
            case .put(let row): #expect(changes.set(row.key, to: row.value) == true)
            case .remove(let name): #expect(changes.remove(name) == true)
            }
        }

        return try await commit(changes, onto: entries, of: name, keepsHistory: keepsHistory)
    }

    /// The document that `link` names.
    func document(of link: StoredLink) async throws -> SampleDocument {
        let size = link.blockCount * StoreGeometry.blockByteCount
        let empty = SimulatedMedium.Buffer(bytes: [UInt8](repeating: 0xff, count: size))
        let filled = try await read(link, into: empty).takeBuffer()
        return try filled.withBytes { try ObjectContents(in: $0).decoded() }
    }

    /// The names and documents of the entries in the tree `root`.
    func documents(in root: StoredLink?) async throws -> [StoreName: SampleDocument] {
        var found: [StoreName: SampleDocument] = [:]

        for row in try await StoredTree<EntryRow>(root: root).allRows(in: space) {
            found[row.key] = try await document(of: row.value)
        }

        return found
    }

    /// Commits `document` as the entry `entry` of the newest revision of the collection `name`.
    mutating func commit(
        _ document: SampleDocument,
        as entry: StoreName,
        of name: StoreName,
        keepsHistory: Bool = true
    ) async throws(StoreFailure) -> CollectionRow {
        let link = try await put(document)
        return try await commit(
            [.put(EntryRow(name: entry, value: link))], onto: try await head(of: name)?.entries, of: name,
            keepsHistory: keepsHistory)
    }
}
