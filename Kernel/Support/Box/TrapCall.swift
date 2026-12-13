/// A request a box makes of the kernel with `svc #0`, decoded from its registers.
///
/// The box's side of the interface is registers: the call's number in x8, its arguments in x0 to x5,
/// the result back in x0. The kernel's side is this enum: once decoded, a request is typed, and a
/// box cannot name a call or an address range that does not exist. What a request may touch is
/// decided by the capabilities the box holds, not here.
public enum TrapCall: Equatable, Sendable {
    /// The numbers of the calls, the box's interface: x8 holds one.
    public enum Number: UInt64, Sendable {
        /// `write(handle, address, length)`: writes `length` bytes from `address` to the capability
        /// `handle` names; returns how many were written.
        case write = 1

        /// `exit(status)`: ends the box; does not return.
        case exit = 2

        /// `growHeap(pageCount)`: maps `pageCount` pages of zeroes at the end of the box's heap;
        /// returns the heap's new end, or the end it has for zero pages.
        case growHeap = 3
    }

    /// Writes the bytes of `buffer` to the capability `handle` names.
    case write(handle: UInt64, buffer: Range<VirtualAddress>)

    /// Ends the box with `status`.
    case exit(status: Int64)

    /// Grows the box's heap by `pageCount` pages.
    case growHeap(pageCount: UInt64)

    /// The request in `number`, with its arguments `x0` to `x2`.
    ///
    /// - Throws: ``TrapError/unknownCall`` for a number no call has; ``TrapError/badAddress`` for a
    ///   buffer that wraps past the end of the address space.
    public init(number: UInt64, x0: UInt64, x1: UInt64, x2: UInt64) throws(TrapError) {
        guard let call = Number(rawValue: number) else {
            throw .unknownCall
        }

        switch call {
        case .write:
            let (end, overflowed) = x1.addingReportingOverflow(x2)

            guard !overflowed else {
                throw .badAddress
            }

            self = .write(handle: x0, buffer: VirtualAddress(x1)..<VirtualAddress(end))

        case .exit:
            self = .exit(status: Int64(bitPattern: x0))

        case .growHeap:
            self = .growHeap(pageCount: x0)
        }
    }
}
