/// A type whose values can be stored: it says what its encoding is called, and writes and reads it.
///
/// The encoding is the type's own, never the layout of its memory, so it outlives the compiler and
/// the program that wrote it. Equal values must encode to equal bytes, since the bytes name the
/// object.
public protocol StoredValue: Sendable {
    /// What its objects hold: the version is the one ``encode(into:)`` writes.
    static var schema: Schema { get }

    /// The value `decoder` reads, encoded as version `version` of the schema, which may be older than
    /// the one it writes now.
    ///
    /// - Throws: ``ObjectError/unsupportedVersion`` for a version it does not read, and
    ///   ``ObjectError/damaged`` for bytes that are no value of it.
    init(from decoder: inout ObjectDecoder, version: UInt32) throws(ObjectError)

    /// Writes the value to `encoder`.
    func encode(into encoder: inout ObjectEncoder)
}
