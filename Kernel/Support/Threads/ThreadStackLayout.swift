/// How the thread-stack region is cut into slots, each a stack above an unmapped guard.
///
/// Arithmetic only: it maps nothing and remembers nothing. The region's place comes from the
/// caller, which has it from the memory map; the shape of a slot is fixed here. Slot `n` starts at
/// `base + n × slotByteCount`; its lower `guardByteCount` bytes stay unmapped, so a stack that
/// overflows faults there instead of reaching the stack of the slot below.
///
/// - Context: Any. Holds values only.
public struct ThreadStackLayout: Sendable {
    /// The size of one slot in bytes: 32 KiB, a guard and a stack.
    public static let slotByteCount: UInt64 = 0x8000

    /// The size of a slot's guard in bytes: 16 KiB, its lower half. A frame smaller than this that
    /// runs off the stack lands in the guard rather than jumping it.
    public static let guardByteCount: UInt64 = 0x4000

    /// The size of a slot's stack in bytes: the rest of the slot, 16 KiB.
    public static let stackByteCount = slotByteCount - guardByteCount

    /// How many pages one stack takes.
    public static let stackPageCount = Int(stackByteCount >> UInt64(PageGeometry.pageShift))

    /// The start of slot 0, a multiple of ``slotByteCount``.
    public let base: VirtualAddress

    /// How many slots the region holds.
    public let slotCount: Int

    /// The layout of `region`, which starts on a slot boundary and holds whole slots, at least one.
    ///
    /// - Important: Traps otherwise: the region is a constant of the memory map, so a wrong one is a
    ///   kernel bug.
    public init(region: Range<VirtualAddress>) {
        let byteCount = region.upperBound.rawValue - region.lowerBound.rawValue
        precondition(region.lowerBound.rawValue % Self.slotByteCount == 0, "the region must start on a slot")
        precondition(byteCount % Self.slotByteCount == 0, "the region must hold whole slots")
        precondition(byteCount > 0, "the region must hold a slot")

        base = region.lowerBound
        slotCount = Int(byteCount / Self.slotByteCount)
    }

    /// The addresses of the stack of `slot`: the slot's upper part, which a stack fills from the top.
    public func stack(ofSlot slot: Int) -> Range<VirtualAddress> {
        let guardEnd = start(ofSlot: slot).advanced(by: Self.guardByteCount)
        return guardEnd..<guardEnd.advanced(by: Self.stackByteCount)
    }

    /// The addresses of the guard of `slot`: the slot's lower part, never mapped.
    public func guardPages(ofSlot slot: Int) -> Range<VirtualAddress> {
        let start = start(ofSlot: slot)
        return start..<start.advanced(by: Self.guardByteCount)
    }

    /// The slot whose guard holds `address`, or nil when the address is in no guard: in a stack, or
    /// outside the region.
    public func slot(guarding address: VirtualAddress) -> Int? {
        guard address >= base else {
            return nil
        }

        let offset = address.rawValue - base.rawValue
        let slot = offset / Self.slotByteCount

        guard slot < UInt64(slotCount), offset % Self.slotByteCount < Self.guardByteCount else {
            return nil
        }

        return Int(slot)
    }

    /// The first address of `slot`, which is the first address of its guard.
    ///
    /// - Important: Traps when the slot is not in the region.
    private func start(ofSlot slot: Int) -> VirtualAddress {
        precondition(slot >= 0 && slot < slotCount, "the slot must be in the region")
        return base.advanced(by: UInt64(slot) * Self.slotByteCount)
    }
}
