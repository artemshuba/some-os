/// The immutable v2 handoff in the two-MiB tree window. Only conventional, write-back pages
/// outside the two loader slots and all tree reservations can become kernel frames.
///
/// - Context: Early boot. Re-scan the bounded map instead of allocating or sorting before the heap.
public struct FirmwareMemory<Source: ByteSource> {
    /// UEFI 2.11 §7.2.3. PhysicalStart, NumberOfPages and Attribute are at offsets 8, 24 and 32.
    private struct Descriptor {
        let kind: UInt32
        let addresses: Range<UInt64>
        let attributes: UInt64

        /// EfiConventionalMemory with EFI_MEMORY_WB and without EFI_MEMORY_RUNTIME.
        var usable: Bool {
            let writeBack: UInt64 = 1 << 3
            let runtime: UInt64 = 1 << 63
            return kind == 7 && attributes & (runtime | writeBack) == writeBack
        }
    }

    /// Handoff magic, little-endian "SOMEBOOT", its version, and sizes of the header and map entries.
    private static var magic: UInt64 { 0x544f_4f42_454d_4f53 }
    private static var version: UInt32 { 2 }
    private static var pageBytes: Int { 4096 }
    private static var minimumStride: Int { 40 }

    /// Bound pairwise overlap checks on this board, including a map full of tiny descriptors.
    private static var maximumDescriptors: Int { 512 }

    /// Where the header names the boot device, and the end of the header's fields.
    private static var bootDeviceOffset: Int { 32 }
    private static var fieldsEnd: Int { 40 }

    /// The checked tree and its read-only backing window including the handoff page.
    private let tree: DeviceTree<Source>
    private let entries: Range<Int>
    private let stride: Int
    private let available: Range<UInt64>

    /// Where the registers of the device the loader came from start; nil when the loader could not say.
    /// The kernel finds out for itself what sits there.
    public let bootDevice: PhysicalAddress?

    /// Checks the entire handoff before the caller can see a free range. On this board RAM starts
    /// with the tree window followed by the entire image reservation, both covered by LoaderData.
    public init?(_ window: Source, header: Int, ram: Range<PhysicalAddress>, imageBytes: UInt64) {
        guard window.byteCount >= Self.pageBytes, header >= 0, header <= window.byteCount - Self.pageBytes,
            header.isMultiple(of: Self.pageBytes),
            let parsed = try? DeviceTree(window), parsed.byteCount <= header, parsed.memory == ram,
            PageGeometry.isPageAligned(ram.lowerBound.rawValue), PageGeometry.isPageAligned(ram.upperBound.rawValue)
        else { return nil }

        let base = ram.lowerBound.rawValue
        let end = ram.upperBound.rawValue
        let treeBytes = UInt64(window.byteCount)
        guard imageBytes > 0, PageGeometry.isPageAligned(imageBytes), PageGeometry.isPageAligned(treeBytes),
            treeBytes <= end - base, imageBytes <= end - base - treeBytes
        else { return nil }

        let slots = base..<(base + treeBytes + imageBytes)
        let mapStart = header + Self.pageBytes
        let step = Int(Self.word(window, header + 24))
        let length = Int(Self.word(window, header + 28))
        guard Self.doubleWord(window, header) == Self.magic, Self.word(window, header + 8) == Self.version,
            Self.word(window, header + 12) == Self.pageBytes, Self.word(window, header + 16) == parsed.byteCount,
            Self.word(window, header + 20) == 1, step >= Self.minimumStride, step.isMultiple(of: 8),
            length > 0, length <= window.byteCount - mapStart, length.isMultiple(of: step),
            length / step <= Self.maximumDescriptors
        else { return nil }

        for offset in (header + Self.fieldsEnd)..<mapStart where window.byte(at: offset) != 0 {
            return nil
        }

        // Registers are never RAM: an address there is not the loader's word, but damage.
        let named = Self.doubleWord(window, header + Self.bootDeviceOffset)
        guard !(base..<end).contains(named) else { return nil }

        bootDevice = named == 0 ? nil : PhysicalAddress(named)
        tree = parsed
        entries = mapStart..<(mapStart + length)
        stride = step
        available = slots.upperBound..<end
        guard validatesMap(over: slots), tree.acceptsReservations({ !$0.overlaps(slots) }) else { return nil }
    }

    /// The first contiguous run large enough for the bitmap, which must cover the whole RAM bank.
    public func bitmapHome(bytes: UInt64) -> Range<PhysicalAddress>? {
        guard bytes > 0, let size = PageGeometry.roundUp(bytes) else { return nil }

        var cursor = PhysicalAddress(available.lowerBound)
        while let run = nextRun(from: cursor) {
            if run.upperBound.rawValue - run.lowerBound.rawValue >= size {
                return run.lowerBound..<run.lowerBound.advanced(by: size)
            }
            cursor = run.upperBound
        }

        return nil
    }

    /// Returns the next maximal run starting at or above a page-aligned cursor. Continue at its end.
    public func nextRun(from cursor: PhysicalAddress) -> Range<PhysicalAddress>? {
        precondition(PageGeometry.isPageAligned(cursor.rawValue))
        var start = max(available.lowerBound, cursor.rawValue)
        while start < available.upperBound, let candidate = conventionalRun(from: start) {
            var lower = candidate.lowerBound
            var upper = candidate.upperBound

            // Reservations may overlap and need not be sorted. Trim outwards to whole pages.
            // If one covers the first page, start the search again after that reservation.
            _ = tree.acceptsReservations { range in
                if range.overlaps(candidate) {
                    let first = PageGeometry.roundDown(range.lowerBound)
                    if first <= candidate.lowerBound {
                        lower = max(lower, PageGeometry.roundUp(range.upperBound) ?? UInt64.max)
                    } else {
                        upper = min(upper, first)
                    }
                }
                return true
            }

            if lower == candidate.lowerBound {
                return PhysicalAddress(lower)..<PhysicalAddress(upper)
            }
            start = lower
        }

        return nil
    }

    /// Find a run without relying on descriptor order. Adjacent descriptors form one range.
    private func conventionalRun(from start: UInt64) -> Range<UInt64>? {
        var lower = available.upperBound
        var upper = lower
        var at = entries.lowerBound
        while at < entries.upperBound {
            let item = descriptor(at)
            if item.usable, item.addresses.upperBound > start, item.addresses.lowerBound < lower {
                lower = max(start, item.addresses.lowerBound)
                upper = min(available.upperBound, item.addresses.upperBound)
            }
            at += stride
        }

        guard lower < upper else { return nil }

        at = entries.lowerBound
        while at < entries.upperBound && upper < available.upperBound {
            let item = descriptor(at)
            if item.usable, item.addresses.lowerBound == upper {
                upper = min(available.upperBound, item.addresses.upperBound)
                at = entries.lowerBound
            } else {
                at += stride
            }
        }

        return lower..<upper
    }

    /// A pair of disjoint LoaderData fragments may cover the two reservations together.
    private func validatesMap(over slots: Range<UInt64>) -> Bool {
        let loaderData: UInt32 = 2
        // The kernel's stage-1 tables support at most 48 physical address bits.
        let physicalLimit: UInt64 = 1 << 48
        var covered: UInt64 = 0
        var at = entries.lowerBound
        while at < entries.upperBound {
            let start = Self.doubleWord(tree.source, at + 8)
            let pages = Self.doubleWord(tree.source, at + 24)
            guard PageGeometry.isPageAligned(start), start < physicalLimit, pages > 0,
                pages <= (physicalLimit - start) / PageGeometry.pageByteCount
            else { return false }

            let item = descriptor(at)
            var previous = entries.lowerBound
            while previous < at {
                guard !descriptor(previous).addresses.overlaps(item.addresses) else { return false }
                previous += stride
            }

            if item.addresses.overlaps(slots) {
                guard item.kind == loaderData else { return false }
                let part = item.addresses.clamped(to: slots)
                covered += part.upperBound - part.lowerBound
            }
            at += stride
        }

        return covered == slots.upperBound - slots.lowerBound
    }

    /// Called only after checking the page count and start address of this entry.
    private func descriptor(_ at: Int) -> Descriptor {
        let start = Self.doubleWord(tree.source, at + 8)
        let size = Self.doubleWord(tree.source, at + 24) * PageGeometry.pageByteCount
        return Descriptor(
            kind: Self.word(tree.source, at), addresses: start..<(start + size),
            attributes: Self.doubleWord(tree.source, at + 32))
    }

    /// Unaligned little-endian fields. The header and descriptor extents were checked above.
    private static func word(_ source: Source, _ at: Int) -> UInt32 {
        var value: UInt32 = 0
        for byte in 0..<4 {
            value |= UInt32(source.byte(at: at + byte)) << (byte * 8)
        }
        return value
    }

    /// A little-endian pair of words.
    private static func doubleWord(_ source: Source, _ at: Int) -> UInt64 {
        UInt64(word(source, at)) | UInt64(word(source, at + 4)) << 32
    }
}
