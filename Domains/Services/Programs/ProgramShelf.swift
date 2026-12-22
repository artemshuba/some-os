import ProgramLibrary
import Store
import StoreFormat
import someOS

/// What one revision of the store says of the programs, and their images, for one question at a time.
///
/// It keeps the list it read last. A question about the same revision reads no list again, so showing all of
/// them costs one read however many there are.
struct ProgramShelf {
    /// The entry with the list.
    private static var manifestKey: Key<ProgramManifest> { Key(ProgramManifest.entry) }

    /// The newest list read.
    private var manifest = ProgramManifest()

    /// The revision ``manifest`` is of; nil before the first read.
    private var revision: UInt64?

    /// Answers `query` from the newest revision of `store`, with pages of `allowance`.
    ///
    /// - Throws: ``StoreError/closed`` when the storage domain that serves `store` is gone: the question may be
    ///   asked again of its next life. Whatever else fails is in the answer.
    mutating func answer(
        _ query: ProgramQuery, from store: borrowing Store, using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> ProgramReply {
        do throws(StoreError) {
            return try await read(query, from: store, using: allowance)
        } catch {
            return ProgramReply(refusing: try Self.refusal(for: error, otherwise: .noStore))
        }
    }

    // MARK: - Private

    /// What a session is told of `error`, which is `otherwise` when the store holds something else than it should.
    ///
    /// - Throws: `error` itself when it only says that this life of the storage domain is over.
    private static func refusal(
        for error: StoreError, otherwise: ProgramRefusal
    ) throws(StoreError) -> ProgramRefusal {
        switch error {
        case .closed: throw error
        case .outOfResources: .noMemory
        case .unavailable, .tooMany, .cancelled: .noStore
        default: otherwise
        }
    }

    /// The image of `program` in `snapshot`, in pages of `allowance`, or why it cannot be had.
    ///
    /// - Throws: ``StoreError/closed``, as ``answer(_:from:using:)`` does.
    private static func image(
        of program: InstalledProgram, in snapshot: borrowing Snapshot, using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> ProgramReply {
        do throws(StoreError) {
            return try await readImage(of: program, in: snapshot, using: allowance)
        } catch {
            return ProgramReply(refusing: try refusal(for: error, otherwise: .incomplete))
        }
    }

    /// The image of `program` in `snapshot`, in pages of `allowance`, when its bytes are the ones listed.
    private static func readImage(
        of program: InstalledProgram, in snapshot: borrowing Snapshot, using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> ProgramReply {
        let key = LargeKey(program.imageName)

        if let refusal = program.refusal(ofImageWith: try await snapshot.length(of: key)) {
            return ProgramReply(refusing: refusal)
        }

        let byteCount = Int(program.imageByteCount)
        let pageCount = (byteCount + PageBuffer.pageByteCount - 1) / PageBuffer.pageByteCount

        guard var image = try? allowance.take(pages: pageCount) else {
            return ProgramReply(refusing: .noMemory)
        }

        var hash = SHA256()
        var offset = 0

        while offset < byteCount {
            let run = try await snapshot.read(
                key, at: UInt64(offset), count: min(LargeKey.maximumTransferByteCount, byteCount - offset),
                using: allowance)

            guard run.byteCount > 0 else {
                return ProgramReply(refusing: .incomplete)
            }

            run.withBytes { bytes in
                hash.update(with: bytes)
                copy(bytes, to: &image, at: offset)
            }
            offset += run.byteCount
        }

        guard hash.finish() == program.imageDigest else {
            return ProgramReply(refusing: .incomplete)
        }

        return ProgramReply(ProgramEntry(program), image: image, byteCount: byteCount)
    }

    /// Writes `bytes` to `image` from `offset` on.
    private static func copy(_ bytes: Span<UInt8>, to image: inout PageBuffer, at offset: Int) {
        image.withMutableBytes { target in
            for index in bytes.indices {
                target[offset + index] = bytes[index]
            }
        }
    }

    /// The program that `query` is about; nil when there is none.
    private func program(for query: ProgramQuery) -> InstalledProgram? {
        switch query {
        case .entry(let position): manifest.programs.indices.contains(position) ? manifest.programs[position] : nil
        case .entryNamed(let name), .image(let name): manifest.program(named: name)
        }
    }

    /// Answers `query` from one snapshot of `store`: a commit in between cannot give the list of the old revision
    /// and the image of the new.
    private mutating func read(
        _ query: ProgramQuery, from store: borrowing Store, using allowance: borrowing PageAllowance
    ) async throws(StoreError) -> ProgramReply {
        let snapshot = try await store.snapshot()
        try await readManifest(in: snapshot, using: allowance)

        guard let program = program(for: query) else {
            return ProgramReply(refusing: .noSuchProgram)
        }

        guard case .image = query else {
            return ProgramReply(ProgramEntry(program))
        }

        return try await Self.image(of: program, in: snapshot, using: allowance)
    }

    /// Reads the list of `snapshot`, unless it was the last one read. A store without a list has no programs.
    private mutating func readManifest(
        in snapshot: borrowing Snapshot, using allowance: borrowing PageAllowance
    ) async throws(StoreError) {
        guard revision != snapshot.revision else {
            return
        }

        manifest = try await snapshot.read(Self.manifestKey, using: allowance) ?? ProgramManifest()
        revision = snapshot.revision
    }
}
