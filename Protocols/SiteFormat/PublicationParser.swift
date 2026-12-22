import StoreFormat

/// Reads one publication as its bytes come, in runs of any length, and checks each part of it before what
/// depends on it: the head, the list of files, then the bytes of every file against its digest.
///
/// It keeps the head or the list, never a file's bytes: those stay with the caller, which is told where in
/// its own run they lie. A publication may be committed only once ``end()`` returns nil.
public struct PublicationParser: Sendable {
    /// Which part comes next.
    private enum Phase {
        case head
        case list(PublicationHead)
        case content([SiteFile])
        case complete
        case refused(PublicationRefusal)
    }

    private var phase = Phase.head

    /// The bytes of the head or of the list that came.
    private var pending: [UInt8] = []

    /// The place in the list of the file whose bytes come.
    private var fileIndex = 0

    /// How many bytes of that file came, and their hash.
    private var fileByteCount: UInt64 = 0
    private var fileHash = SHA256()

    /// A parser at the start of a publication.
    public init() {}

    /// What the bytes from `position` on say next. Moves `position` past those that were needed for it; asked
    /// again until it says ``PublicationEvent/needsMore``, it takes all of them.
    public mutating func next(in bytes: Span<UInt8>, from position: inout Int) -> PublicationEvent {
        switch phase {
        case .head:
            return readHead(from: bytes, at: &position)
        case .list(let head):
            return readList(of: head, from: bytes, at: &position)
        case .content(let files):
            return readContent(of: files, from: bytes, at: &position)
        case .complete:
            return position < bytes.count ? refuse(.trailingBytes) : .needsMore
        case .refused(let refusal):
            return .refused(refusal)
        }
    }

    /// What is wrong with the publication when no more bytes come; nil when it is whole and right.
    public mutating func end() -> PublicationRefusal? {
        switch phase {
        case .complete:
            return nil
        case .refused(let refusal):
            return refusal
        case .head, .list, .content:
            _ = refuse(.cut)
            return .cut
        }
    }

    // MARK: - Parts

    private mutating func readHead(from bytes: Span<UInt8>, at position: inout Int) -> PublicationEvent {
        let isWhole = gather(PublicationHead.byteCount, from: bytes, at: &position)

        // A client that speaks another protocol waits for an answer: it hears so at its first wrong byte.
        guard zip(pending, PublicationHead.magic.utf8).allSatisfy({ $0 == $1 }) else {
            return refuse(.notAPublication)
        }

        guard isWhole else {
            return .needsMore
        }

        guard let head = PublicationHead(pending) else {
            return refuse(.notAPublication)
        }

        pending.removeAll()

        switch head.action {
        case .publish:
            return startList(of: head, from: bytes, at: &position)
        case .rollBack:
            phase = .complete
            return .request(.rollBack(to: head.target, expecting: head.expected))
        case .state:
            phase = .complete
            return .request(.state)
        }
    }

    /// Goes on to the list of `head`, unless it says more than a site may have.
    private mutating func startList(
        of head: PublicationHead, from bytes: Span<UInt8>, at position: inout Int
    ) -> PublicationEvent {
        guard head.fileCount <= PublishedList.maximumFileCount else {
            return refuse(.list(.tooManyFiles))
        }

        // The list takes less room here than in the manifest, so a longer one never fits there.
        guard head.listByteCount <= PublishedList.maximumByteCount else {
            return refuse(.list(.tooLarge))
        }

        phase = .list(head)
        return readList(of: head, from: bytes, at: &position)
    }

    private mutating func readList(
        of head: PublicationHead, from bytes: Span<UInt8>, at position: inout Int
    ) -> PublicationEvent {
        guard gather(head.listByteCount, from: bytes, at: &position) else {
            return .needsMore
        }

        guard let files = Self.files(head.fileCount, in: pending) else {
            return refuse(.damagedList)
        }

        do throws(PublishedListError) {
            let list = try PublishedList(files, digest: SHA256.digest(of: pending.span))
            pending = []
            phase = .content(files)
            return .request(.publish(list, expecting: head.expected))
        } catch {
            return refuse(.list(error))
        }
    }

    /// Takes the bytes of the file under way, or ends it. The end of the last one completes the publication.
    private mutating func readContent(
        of files: [SiteFile], from bytes: Span<UInt8>, at position: inout Int
    ) -> PublicationEvent {
        let index = fileIndex
        let missingByteCount = files[index].byteCount - fileByteCount

        guard missingByteCount > 0 else {
            guard fileHash.finish() == files[index].digest else {
                return refuse(.wrongContent(index))
            }

            fileIndex += 1
            fileByteCount = 0
            fileHash = SHA256()
            if fileIndex == files.count { phase = .complete }
            return .fileEnded(index)
        }

        guard position < bytes.count else {
            return .needsMore
        }

        let count = Int(min(missingByteCount, UInt64(bytes.count - position)))
        let range = position..<position + count
        let offset = fileByteCount
        fileHash.update(with: bytes.extracting(range))
        fileByteCount += UInt64(count)
        position = range.upperBound
        return .content(range, file: index, offset: offset)
    }

    // MARK: - Steps

    /// The `count` files that `bytes` list, and nothing after them; nil when they do not.
    private static func files(_ count: Int, in bytes: [UInt8]) -> [SiteFile]? {
        var reader = ByteReader(bytes)
        var files: [SiteFile] = []

        for _ in 0..<count {
            guard let pathByteCount: UInt16 = reader.readInteger(), let typeByteCount: UInt8 = reader.readInteger(),
                let byteCount: UInt64 = reader.readInteger(), let digest = reader.readBytes(Digest.byteCount),
                let path = reader.readBytes(Int(pathByteCount)), let type = reader.readBytes(Int(typeByteCount))
            else {
                return nil
            }

            files.append(
                SiteFile(path: path, type: type, byteCount: byteCount, digest: Digest(in: digest.span, at: 0)))
        }

        return reader.remainingByteCount == 0 ? files : nil
    }

    /// Moves bytes to ``pending`` until it has `count`; returns whether it has.
    private mutating func gather(_ count: Int, from bytes: Span<UInt8>, at position: inout Int) -> Bool {
        while pending.count < count, position < bytes.count {
            pending.append(bytes[position])
            position += 1
        }

        return pending.count == count
    }

    /// Refuses the publication for good.
    private mutating func refuse(_ refusal: PublicationRefusal) -> PublicationEvent {
        pending = []
        phase = .refused(refusal)
        return .refused(refusal)
    }
}
