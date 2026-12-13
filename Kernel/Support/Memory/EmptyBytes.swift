/// No bytes: the content of pages that start as zeroes.
public struct EmptyBytes: ByteSource {
    public var byteCount: Int { 0 }

    public init() {}

    /// Never called: there is no offset inside no bytes.
    public func byte(at offset: Int) -> UInt8 {
        preconditionFailure("no byte lies inside empty bytes")
    }
}
