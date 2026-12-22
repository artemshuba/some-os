/// A request a box makes of the kernel with `svc #0`, decoded from its registers.
///
/// The box's side of the interface is registers: the call's number in x8, its arguments in x0 to x5,
/// the result back in x0. The kernel's side is this enum: once decoded, a request is typed, and a
/// box cannot name a call or an address range that does not exist. What a request may touch is
/// decided by the capabilities the box holds, not here.
public enum TrapCall: Equatable, Sendable {
    /// A range of the box's memory a call names.
    public typealias Buffer = Range<VirtualAddress>

    /// The numbers of the calls, the box's interface: x8 holds one.
    public enum Number: UInt64, Sendable {
        /// `write(handle, address, length)`: writes `length` bytes from `address` to the capability
        /// `handle` names, waiting while there is no room; returns how many were written. Those are all,
        /// unless the reader of a pipe left meanwhile.
        case write = 1

        /// `exit(status)`: ends the box; does not return.
        case exit = 2

        /// `growHeap(pageCount)`: maps `pageCount` pages of zeroes at the end of the box's heap;
        /// returns the heap's new end, or the end it has for zero pages.
        case growHeap = 3

        /// `read(handle, address, length)`: reads up to `length` bytes, and at most
        /// ``readByteLimit`` of a console's, from the input `handle` names to `address`; waits while there are none;
        /// returns how many were read, and 0 at the end of the input, which for a pipe comes once its
        /// writer left and every byte was read.
        case read = 4
    }

    /// Writes the bytes of `buffer` to the capability `handle` names.
    case write(handle: UInt64, buffer: Buffer)

    /// Ends the box with `status`.
    case exit(status: Int64)

    /// Grows the box's heap by `pageCount` pages.
    case growHeap(pageCount: UInt64)

    /// Reads from the input `handle` names to `buffer`.
    case read(handle: UInt64, buffer: Buffer)

    /// How many bytes one `read` of a console's input gives at most. A pipe gives up to all it holds.
    public static let readByteLimit = 64

    /// The status a program exits with when it stops only because nobody is left to read its output. Shells
    /// report the same number for it. The kernel gives it no meaning: any program may exit with it.
    public static let readerGoneStatus: Int64 = 141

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
            self = .write(handle: x0, buffer: try Self.buffer(at: x1, byteCount: x2))

        case .read:
            self = .read(handle: x0, buffer: try Self.buffer(at: x1, byteCount: x2))

        case .exit:
            self = .exit(status: Int64(bitPattern: x0))

        case .growHeap:
            self = .growHeap(pageCount: x0)
        }
    }

    /// The addresses of `byteCount` bytes from `address`.
    ///
    /// - Throws: ``TrapError/badAddress`` when they wrap past the end of the address space.
    private static func buffer(at address: UInt64, byteCount: UInt64) throws(TrapError) -> Buffer {
        let (end, overflowed) = address.addingReportingOverflow(byteCount)

        guard !overflowed else {
            throw .badAddress
        }

        return VirtualAddress(address)..<VirtualAddress(end)
    }
}
