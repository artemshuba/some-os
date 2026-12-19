import ArchAssembly
import Support

/// A box's address space: its translation tree, its address space identifier, and the page frames
/// behind both, all of which go back when it ends.
///
/// The tree's level 0 table has two live entries. Entry 0 is a copy of the kernel's: the same
/// level 1 table, so the kernel is mapped in every box as it is in its own tree, EL1-only, never
/// executable at EL0, and global. Entry 1 is the box's region (``BoxLayout/region``), mapped only
/// through ``load(_:at:pageCount:for:)``, with the box uses of ``MemoryUse``, all tagged with the
/// identifier. So the box can reach nothing but its own pages, and a switch between boxes needs no
/// TLB maintenance.
///
/// Made and ended by ``KernelMemory``, which owns the frames and the identifiers: every frame
/// comes from one run (``BoxFrameBudget``), and the run goes back whole. Dropping the space without
/// ending it traps, as dropping the run does.
///
/// - Context: Thread, the box's own, one caller at a time.
public struct BoxAddressSpace: ~Copyable {
    /// The level 0 entry that holds the kernel's mappings.
    private static let kernelEntryIndex = 0

    /// Where an address space identifier sits in `TTBR0_EL1`: bits 63:48 (Arm DDI 0487 M.d,
    /// D24.2.208).
    private static let identifierShift: UInt64 = 48

    /// The box's address space identifier, 1 to 255.
    let identifier: UInt16

    /// Every frame the box may use.
    private let run: PageFrameRun

    /// The frames of ``run`` not used yet.
    private var budget: BoxFrameBudget

    /// What the box's region holds, page by page: the record the kernel reads the box's memory by.
    private var mappings = BoxMappings()

    /// The box's level 0 table.
    private let root: PhysicalAddress

    /// The value of `TTBR0_EL1` that runs the box: its level 0 table and its identifier.
    var tableBase: UInt64 {
        root.rawValue | UInt64(identifier) << Self.identifierShift
    }

    /// An empty box over the frames of `run`, tagged with `identifier`: its level 0 table, the first
    /// frame of the run, holds the kernel's entry and nothing else.
    init(frames run: consuming PageFrameRun, identifier: UInt16) {
        var budget = BoxFrameBudget(frames: run.addresses)

        guard let root = budget.takeTableFrame() else {
            preconditionFailure("a box's frames hold at least its level 0 table")
        }

        var memory = IdentityTableMemory()

        for index in 0..<TranslationGeometry.entriesPerTable {
            memory.setEntry(index, ofTableAt: root, to: 0)
        }

        let kernelEntry = memory.entry(Self.kernelEntryIndex, ofTableAt: LiveTranslation.root)
        memory.setEntry(Self.kernelEntryIndex, ofTableAt: root, to: kernelEntry)
        arch_synchronize_tables()

        self.identifier = identifier
        self.run = run
        self.budget = budget
        self.root = root
    }

    /// Maps `pageCount` new pages at `address` for `use`, one of the box uses, with the bytes of
    /// `content` at their start and zeroes after them, and makes them visible to the box before it
    /// returns.
    ///
    /// The frames come from the budget, the tables the mapping needs too. Code is made fetchable:
    /// the data cache is cleaned over it and the instruction cache invalidated.
    ///
    /// Every check comes before the first frame is taken or the first entry written, so a failure
    /// changes nothing and the box may ask again: the budget must hold the pages and every table
    /// their mapping needs (``TranslationTables/newTableCount(toMapPagesOf:)``). Nothing between
    /// the checks and the mapping yields the CPU, so nothing else changes the tree meanwhile.
    ///
    /// - Throws: ``BoxError/outsideRegion`` when the pages are not whole, or not all inside the
    ///   box's region; ``BoxError/contentTooLarge`` when `content` does not fit them;
    ///   ``BoxError/alreadyMapped`` when one of them is mapped; ``BoxError/outOfFrames`` when the
    ///   budget cannot give the frames and the tables.
    public mutating func load<Content: ByteSource>(
        _ content: Content,
        at address: VirtualAddress,
        pageCount: Int,
        for use: MemoryUse
    ) throws(BoxError) {
        guard let pages = BoxLayout.pages(at: address, count: pageCount) else {
            throw .outsideRegion
        }

        let byteCount = pages.upperBound.rawValue - pages.lowerBound.rawValue

        guard UInt64(content.byteCount) <= byteCount else {
            throw .contentTooLarge
        }

        // The page count first: it bounds the walk that counts the tables.
        guard pageCount <= budget.remainingPageCount else {
            throw .outOfFrames
        }

        guard
            let tableCount = TranslationTables(root: root, memory: IdentityTableMemory()).newTableCount(
                toMapPagesOf: pages)
        else {
            throw .alreadyMapped
        }

        guard tableCount <= budget.remainingPageCount - pageCount, let frames = budget.take(pageCount: pageCount)
        else {
            throw .outOfFrames
        }

        MappedBytes(addresses: frames).fill(from: content)

        if use == .boxCode {
            arch_synchronize_instruction_fetch(frames.lowerBound.rawValue, byteCount)
        }

        map(frames, at: address, for: use)
    }

    /// Calls `body` with the bytes of `range`, in order, a span per stretch of frames, when the box
    /// has all of `range` mapped for `access`. Returns the byte count, or nil when it is not mapped
    /// so; nothing is called then.
    ///
    /// The bytes are read through the kernel's map of the frames, never through the box's
    /// addresses, so it does not matter which tree is active. A span cannot outlive the call that
    /// gets it, so nothing keeps a view of the box's memory past this one.
    public func withBytes(
        of range: Range<VirtualAddress>,
        for access: BoxMappings.Access,
        _ body: (Span<UInt8>) -> Void
    ) -> Int? {
        guard let backing = mappings.backing(of: range, for: access) else {
            return nil
        }

        var byteCount = 0

        for frames in backing {
            let bytes = MappedBytes(addresses: frames)
            byteCount += bytes.byteCount
            bytes.withSpan(body)
        }

        return byteCount
    }

    /// Whether the box has all of `range` mapped for `access`.
    public func isMapped(_ range: Range<VirtualAddress>, for access: BoxMappings.Access) -> Bool {
        mappings.backing(of: range, for: access) != nil
    }

    /// Writes the bytes of `content` to the box's memory from `address` on, when the box has all of that
    /// range mapped for writing. Returns whether it has; nothing is written otherwise.
    ///
    /// The frames come from the kernel's own record and are written through its own map, so the range
    /// may cross pages whose frames are not consecutive, and the box's tables are never trusted.
    public func write<Content: ByteSource>(_ content: Content, at address: VirtualAddress) -> Bool {
        let (end, overflowed) = address.rawValue.addingReportingOverflow(UInt64(content.byteCount))

        guard !overflowed, let backing = mappings.backing(of: address..<VirtualAddress(end), for: .write) else {
            return false
        }

        var offset = 0

        for frames in backing {
            let bytes = MappedBytes(addresses: frames)
            bytes.copy(from: content, at: offset)
            offset += bytes.byteCount
        }

        return true
    }

    /// Ends the box: switches the CPU back to the kernel's tree and removes the box's TLB entries,
    /// so that nothing can walk its tables any more; returns every frame it had, tables included.
    /// Its identifier is free to reuse once this returns.
    ///
    /// - Important: Run on the box's thread after the box's last run; only then is no box running
    ///   on this tree.
    consuming func end() -> PageFrameRun {
        arch_set_translation_table_base(LiveTranslation.kernelTableBase)
        arch_forget_address_space(UInt64(identifier))
        return run
    }

    /// Maps `frames` at `address` for `use` in the box's tree, and records them.
    ///
    /// - Precondition: `load` checked the range, that none of it is mapped, and that the budget
    ///   holds the tables, so the mapping cannot fail.
    private mutating func map(_ frames: Range<PhysicalAddress>, at address: VirtualAddress, for use: MemoryUse) {
        var tables = TranslationTables(root: root, memory: IdentityTableMemory())

        do {
            try tables.map(frames, at: address, for: use, tablesFrom: &budget)
        } catch {
            preconditionFailure("a box mapping checked beforehand failed")
        }

        arch_synchronize_tables()
        mappings.record(frames, at: address, for: use)
    }
}
