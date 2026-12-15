/// Why bytes are not the object, or the value, that was asked for, or a value cannot be an object.
public enum ObjectError: Error, Equatable, Sendable {
    /// The bytes are no object, or the payload is no value of its type.
    case damaged

    /// The object holds a value of another type.
    case wrongSchema

    /// The object's type is the one asked for, in a version the program does not read.
    case unsupportedVersion

    /// The value's object would be larger than ``StoreGeometry/maximumObjectByteCount``.
    case tooLarge

    /// The value has more links than ``ObjectHeader/maximumLinkCount``.
    case tooManyLinks
}
