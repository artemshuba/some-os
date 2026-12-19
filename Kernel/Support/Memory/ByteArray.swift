/// Bytes the kernel made itself, as a source to copy from.
public struct ByteArray: ByteSource {
    private let bytes: [UInt8]

    public var byteCount: Int { bytes.count }

    public init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    public func byte(at offset: Int) -> UInt8 {
        bytes[offset]
    }
}
