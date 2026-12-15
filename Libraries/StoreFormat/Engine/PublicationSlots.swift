import _Concurrency

/// What the three slots of a store's publications hold, two copies each, and which of them is current.
struct PublicationSlots: Sendable {
    /// The current publication, and the one before it.
    struct Pair: Equatable, Sendable {
        /// The current one.
        let current: Publication

        /// The one before; nil when the current one is the first.
        let predecessor: Publication?

        /// Both, the current one first.
        var all: [Publication] { [current] + (predecessor.map { [$0] } ?? []) }
    }

    /// Where everything lies.
    private let layout: StoreLayout

    /// What each slot's two blocks hold.
    private var readings: [[Publication.Reading]] = []

    /// Whether a fresh extent's mark lies where the first slot's first copy does.
    private(set) var hasFreshMark = false

    /// Reads the slots of the store on `medium`, laid out as `layout` says.
    ///
    /// - Throws: ``StoreFailure/medium``.
    init<Medium: StoreMedium & ~Copyable>(
        on medium: borrowing Medium,
        _ layout: StoreLayout
    ) async throws(StoreFailure) {
        self.layout = layout

        for slot in 0..<StoreLayout.slotCount {
            let blocks = layout.publicationBlocks(slot: slot)
            var copies: [Publication.Reading] = []

            for block in [blocks.primary, blocks.mirror] {
                let buffer = try await medium.read(block, into: try medium.makeBuffer(blockCount: 1))
                copies.append(buffer.withBytes { Publication.reading($0, ofSlot: slot) })

                if block == FreshMark.block {
                    hasFreshMark = buffer.withBytes { FreshMark.isAny($0) }
                }
            }

            readings.append(copies)
        }
    }

    /// Whether the first copy of the first slot is all zero.
    var isFirstBlockBlank: Bool { readings[0][0] == .blank }

    /// The current publication and its predecessor; nil when there is no whole one.
    ///
    /// One whole copy is enough: a loss of power may leave no more. The newest one wins, and everything
    /// around it must be what publishing it would have left.
    ///
    /// - Throws: ``StoreFailure/unsupportedFormat``, ``StoreFailure/otherExtent(blockCount:)``, and
    ///   ``StoreFailure/damaged(block:)`` when no loss of power leaves what is there.
    func pair() throws(StoreFailure) -> Pair? {
        guard let current = try newest() else {
            return nil
        }

        guard !(hasFreshMark && current.generation > Publication.firstGeneration) else {
            throw .damaged(block: FreshMark.block)
        }

        guard current.generation > Publication.firstGeneration else {
            return Pair(current: current, predecessor: nil)
        }

        let before = current.generation - 1
        let slot = Int(before % UInt64(StoreLayout.slotCount))
        let predecessor = wholeCopies(ofSlot: slot).first { $0.generation == before }

        guard let predecessor, current.follows(predecessor) else {
            throw .damaged(block: layout.publicationBlocks(slot: slot).primary)
        }

        // The third slot has what came before both, unless the next one was cut short in it.
        let third = StoreLayout.slotCount - current.slot - slot

        guard wholeCopies(ofSlot: third).allSatisfy({ $0.generation + 1 == before }) else {
            throw .damaged(block: layout.publicationBlocks(slot: third).primary)
        }

        return Pair(current: current, predecessor: predecessor)
    }

    /// The blocks where `publication` should be and is not.
    func blocksWithout(_ publication: Publication) -> [Int] {
        let blocks = layout.publicationBlocks(slot: publication.slot)
        return zip([blocks.primary, blocks.mirror], readings[publication.slot])
            .filter { $0.1 != .whole(publication) }.map { $0.0 }
    }

    /// The whole publications in slot `slot`.
    private func wholeCopies(ofSlot slot: Int) -> [Publication] {
        readings[slot].compactMap { reading in
            guard case .whole(let publication) = reading else {
                return nil
            }

            return publication
        }
    }

    /// The whole publication of the highest generation; nil when there is none.
    private func newest() throws(StoreFailure) -> Publication? {
        var newest: Publication?

        for slot in 0..<StoreLayout.slotCount {
            guard !readings[slot].contains(.unsupported) else {
                throw .unsupportedFormat
            }

            let copies = wholeCopies(ofSlot: slot)

            if let other = copies.first(where: { $0.blockCount != layout.blockCount }) {
                throw .otherExtent(blockCount: other.blockCount)
            }

            if copies.count > 1, copies[0].generation == copies[1].generation, copies[0] != copies[1] {
                throw .damaged(block: layout.publicationBlocks(slot: slot).primary)
            }

            for copy in copies where copy.generation > newest?.generation ?? 0 {
                newest = copy
            }
        }

        return newest
    }
}
