extension DeviceTree {
    /// Visits every fixed reservation. The visitor can reject a conflict by returning false.
    /// The caller must discard all results on failure. No allocation or storage for a list.
    ///
    /// - Context: Early boot. Both the EFI loader and kernel check the same single-bank board.
    public func acceptsReservations(_ accept: (Range<UInt64>) -> Bool) -> Bool {
        guard acceptsReservationBlock(accept) else { return false }

        var children = root.children
        var found = false
        while let child = children.next() {
            if child.name == "reserved-memory" {
                guard !found, acceptsReservedNodes(child, accept) else { return false }
                found = true
            }
        }

        return true
    }

    /// DTSpec v0.4 §§5.2–5.3. The list ends with two zero doublewords before the structure.
    private func acceptsReservationBlock(_ accept: (Range<UInt64>) -> Bool) -> Bool {
        let reservationOffsetField = 16
        let pairBytes = 16
        var offset = Int(word(at: reservationOffsetField))
        guard offset >= Self.headerByteCount, offset.isMultiple(of: 8) else { return false }

        func doubleWord(_ at: Int) -> UInt64 {
            UInt64(word(at: at)) << 32 | UInt64(word(at: at + Self.wordByteCount))
        }

        while offset <= min(structure.lowerBound, strings.lowerBound) - pairBytes {
            let start = doubleWord(offset)
            let size = doubleWord(offset + pairBytes / 2)
            if start == 0 && size == 0 { return true }

            guard size > 0, size <= UInt64.max - start, accept(start..<(start + size)) else { return false }
            offset += pairBytes
        }

        return false
    }

    /// DTSpec v0.4 §3.5. Require root cell widths, identity translation and fixed reg tuples.
    private func acceptsReservedNodes(_ node: Node, _ accept: (Range<UInt64>) -> Bool) -> Bool {
        func matches(_ name: StaticString, _ expected: UInt32?) -> Bool {
            guard let property = node.property(name), property.byteCount == Self.wordByteCount,
                let width = property.cell(0), width > 0, width <= Node.cellsPerUInt64
            else { return false }

            return width == expected
        }

        guard matches("#address-cells", node.parentAddressCells), matches("#size-cells", node.parentSizeCells),
            node.property("ranges")?.byteCount == 0
        else { return false }

        var children = node.children
        while let child = children.next() {
            var index = 0
            while let block = child.registerBlock(index) {
                guard block.byteCount > 0, block.byteCount <= UInt64.max - block.start,
                    accept(block.start..<(block.start + block.byteCount))
                else { return false }
                index += 1
            }

            // A dynamic request (size without reg) has no address to withhold.
            guard index > 0 else { return false }
        }

        return true
    }
}
