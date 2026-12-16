import _Concurrency

/// Reading every copy of something, and writing one again that is not whole.
extension ObjectSpace where Medium: ~Copyable {
    /// Reads every copy of the object that `link` names, whose places lie in the pool, and returns it; nil when it
    /// is lost. A bad copy is written again when `mayRepair` is true.
    ///
    /// - Throws: ``StoreFailure/medium`` when the medium does nothing any more, as all here do.
    func examine(
        _ link: StoredLink,
        repairing mayRepair: Bool,
        _ report: inout ScrubReport
    ) async throws(StoreFailure) -> WalkedObject? {
        let primary = link.places.primary
        var object: WalkedObject?
        report.objectCount += 1

        guard let mirror = link.places.mirror, !primary.isFragmented else {
            report.blockCount += primary.blockCount

            do throws(StoreFailure) {
                return try await walkedObject(of: link)
            } catch {
                try await checkMedium(after: error)
                report.noteLoss(at: primary.block)
                return nil
            }
        }

        guard primary.blockCount == 1 else {
            report.noteLoss(at: primary.block)
            return nil
        }

        let copies = BlockPair(primary: primary.block, mirror: mirror.block)

        _ = try await examineCopies(at: copies, repairing: mayRepair, &report) { bytes in
            let found = WalkedObject(link, in: bytes)
            object = object ?? found
            return found != nil
        }

        return object
    }

    /// Reads both lists of the pieces of the object that `link` names, whose places lie in the pool, and returns
    /// the pieces; nil when both are lost. A bad copy is written again when `mayRepair` is true.
    func examinePieces(
        of link: StoredLink,
        repairing mayRepair: Bool,
        _ report: inout ScrubReport
    ) async throws(StoreFailure) -> [Range<Int>]? {
        let primary = link.places.primary

        guard let mirror = link.places.mirror else {
            report.noteLoss(at: primary.block)
            return nil
        }

        var pieces: [Range<Int>] = []
        let copies = BlockPair(primary: primary.block, mirror: mirror.block)

        let isWhole = try await examineCopies(at: copies, repairing: mayRepair, &report) { bytes in
            guard let descriptor = FragmentDescriptor(of: link, in: bytes) else {
                return false
            }

            pieces = descriptor.runs.map { $0.blocks }
            return true
        }

        guard isWhole else {
            return nil
        }

        guard pieces.allSatisfy({ layout.pool.contains($0) }) else {
            report.noteLoss(at: primary.block)
            return nil
        }

        return pieces
    }

    /// Reads both of `blocks`, the copies of one block, and returns whether `isWhole` finds one whole. The other is
    /// then written again when it is not, and `mayRepair` is true.
    ///
    /// Both copies are the same bytes, and `isWhole` says that these are the ones their parent names. So what is
    /// written is what has to be there, and a loss of power meanwhile leaves the copy it was read from.
    func examineCopies(
        at blocks: BlockPair,
        repairing mayRepair: Bool,
        _ report: inout ScrubReport,
        where isWhole: (Span<UInt8>) -> Bool
    ) async throws(StoreFailure) -> Bool {
        var first = try await wholeCopy(at: blocks.primary, where: isWhole)
        var second = try await wholeCopy(at: blocks.mirror, where: isWhole)
        let isFirstWhole = first != nil
        let isSecondWhole = second != nil
        report.blockCount += StoreEngine<Medium>.copyCount

        guard isFirstWhole || isSecondWhole else {
            report.noteLoss(at: blocks.primary)
            return false
        }

        if isFirstWhole != isSecondWhole, let whole = isFirstWhole ? first.take() : second.take() {
            let bad = isFirstWhole ? blocks.mirror : blocks.primary
            try await replace(bad, with: whole, mayRepair, &report, where: isWhole)
        }

        return true
    }

    /// Has a scrub go on after `failure` to read or write one place, unless the medium does nothing any more: a
    /// disk that is gone, or a task that was cancelled, says nothing of what lies there.
    ///
    /// - Throws: `failure`.
    func checkMedium(after failure: StoreFailure) async throws(StoreFailure) {
        if case .damaged = failure {
            return
        }

        let blocks = layout.publicationBlocks(slot: 0)

        for block in [blocks.primary, blocks.mirror] {
            do throws(StoreFailure) {
                _ = try await medium.read(block, into: try medium.makeBuffer(blockCount: 1))
                return
            } catch {
                continue
            }
        }

        throw failure
    }

    /// Notes that the copy in `block` is bad, and writes `whole`, the other one, there when `mayRepair` is true.
    private func replace(
        _ block: Int,
        with whole: consuming Medium.Buffer,
        _ mayRepair: Bool,
        _ report: inout ScrubReport,
        where isWhole: (Span<UInt8>) -> Bool
    ) async throws(StoreFailure) {
        report.noteBadCopy(at: block)

        guard mayRepair else {
            return
        }

        do throws(StoreFailure) {
            _ = try await medium.write(whole, at: block)
            try await medium.flush()
        } catch {
            return try await checkMedium(after: error)
        }

        if try await wholeCopy(at: block, where: isWhole) != nil {
            report.repairedCopyCount += 1
        }
    }

    /// What lies in `block`; nil when it cannot be read, or `isWhole` finds that it is not whole.
    private func wholeCopy(
        at block: Int,
        where isWhole: (Span<UInt8>) -> Bool
    ) async throws(StoreFailure) -> Medium.Buffer? {
        do throws(StoreFailure) {
            let buffer = try await medium.read(block, into: try medium.makeBuffer(blockCount: 1))

            guard buffer.withBytes(isWhole) else {
                return nil
            }

            return buffer
        } catch {
            try await checkMedium(after: error)
            return nil
        }
    }
}
