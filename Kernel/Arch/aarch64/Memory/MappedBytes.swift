import Support

/// Bytes of RAM the kernel maps at their own addresses, behind a checked surface: a box's page
/// frames, which the kernel fills and reads for the box, and the programs it loads, in the kernel's
/// constants or in a page buffer the kernel holds, which it only reads.
///
/// The one place a box's memory or a program's file becomes a pointer. Every access is checked
/// against the byte count, so code that holds one reads and writes only these bytes.
///
/// - Important: The memory must stay mapped and the holder's while the value is used: a box's frames
///   until the box ends, a buffer until it is dropped, the constants for good. Writing the constants
///   faults.
/// - Context: Any. Allocates nothing.
@safe
public struct MappedBytes: ByteSource {
    /// The bytes, by their physical address, which is also the kernel's.
    public let addresses: Range<PhysicalAddress>

    /// How many bytes there are.
    public var byteCount: Int {
        Int(addresses.upperBound.rawValue - addresses.lowerBound.rawValue)
    }

    /// The bytes of `addresses`, which the kernel maps at their own addresses and never at zero.
    public init(addresses: Range<PhysicalAddress>) {
        precondition(addresses.lowerBound.rawValue != 0, "mapped bytes never start at address zero")
        self.addresses = addresses
    }

    /// The byte `offset` bytes from the start.
    public func byte(at offset: Int) -> UInt8 {
        precondition(offset >= 0 && offset < byteCount, "a byte inside the mapped bytes")
        return unsafe start.load(fromByteOffset: offset, as: UInt8.self)
    }

    /// Calls `body` with the bytes as a span, which cannot outlive the call.
    public func withSpan(_ body: (Span<UInt8>) -> Void) {
        // Valid because the bytes are mapped and the holder's while this runs (the type's rule), and
        // the span, bound to the buffer here, cannot escape `body`.
        let buffer = unsafe UnsafeBufferPointer(start: start.assumingMemoryBound(to: UInt8.self), count: byteCount)
        let span = unsafe Span(_unsafeElements: buffer)
        body(span)
    }

    /// Writes the bytes of `source` at the start and zeroes the rest.
    ///
    /// - Important: Traps when `source` has more bytes than these.
    func fill<Source: ByteSource>(from source: Source) {
        precondition(source.byteCount <= byteCount, "a source that fits the mapped bytes")
        unsafe start.initializeMemory(as: UInt8.self, repeating: 0, count: byteCount)

        for offset in 0..<source.byteCount {
            unsafe start.storeBytes(of: source.byte(at: offset), toByteOffset: offset, as: UInt8.self)
        }
    }

    /// Writes the bytes of `source` from `offset` on, as many as there are bytes here.
    ///
    /// - Important: Traps when `source` has fewer left.
    func copy<Source: ByteSource>(from source: Source, at offset: Int) {
        precondition(offset >= 0 && byteCount <= source.byteCount - offset, "a source that fills the mapped bytes")

        for index in 0..<byteCount {
            unsafe start.storeBytes(of: source.byte(at: offset + index), toByteOffset: index, as: UInt8.self)
        }
    }

    /// The first byte, as a pointer. Valid because the bytes are RAM or constants the kernel maps at
    /// their own addresses, and they never start at address zero.
    private var start: UnsafeMutableRawPointer {
        guard let pointer = unsafe UnsafeMutableRawPointer(bitPattern: UInt(addresses.lowerBound.rawValue)) else {
            preconditionFailure("mapped bytes never start at address zero")
        }

        return unsafe pointer
    }
}
