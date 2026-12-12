/// Something bytes can be read from at an offset: memory a loader filled, an array in a test.
///
/// The mirror of ``ByteSink``: a reader of a binary format takes its input as a generic parameter,
/// `<Source: ByteSource>`, so the same reader runs over the machine's memory in the kernel and over
/// an array in a host test. It is read one byte at a time on purpose. With the MMU off every data
/// access is to Device memory, where an unaligned load of a wider integer faults, and a one-byte
/// load is never unaligned; the reader assembles wider values from bytes.
///
/// It is a protocol and not a `Span` because a type that stores a `Span` must declare a lifetime
/// dependency, which Swift 6.4.3 offers only as an experimental feature.
///
/// - Important: The byte count and contents must stay constant for the lifetime of the reader
///   and its views. A reader may validate offsets once and rely on them on later passes.
///
/// - Context: Any. Reading a byte allocates nothing and takes no lock.
public protocol ByteSource {
    /// How many bytes there are.
    var byteCount: Int { get }

    /// The byte `offset` bytes from the start.
    ///
    /// - Important: Traps when `offset` is outside `0..<byteCount`. A reader checks its offsets
    ///   against `byteCount` first, because they come from the data it reads.
    func byte(at offset: Int) -> UInt8
}
