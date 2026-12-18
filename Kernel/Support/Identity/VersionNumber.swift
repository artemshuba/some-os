/// The numbers of a version of the system, as `SystemIdentity.version` writes them: `N.N.N`, then
/// optionally a hyphen and a suffix of ASCII letters, digits, dots and hyphens, as in `0.1.0-dev`.
///
/// The suffix is only checked: the numbers of `0.1.0-dev` are those of `0.1.0`. This is the
/// system's own version check, not SemVer, so nothing here orders two suffixes.
///
/// Compiled into the Swift programs in boxes, whose `ProcessInfo` reads the system's version with
/// it, and tested on the host. The kernel does not use it.
public struct VersionNumber: Equatable, Sendable {
    /// What separates the numbers, and what starts the suffix.
    private static let dot = UInt8(ascii: ".")
    private static let hyphen = UInt8(ascii: "-")

    /// The base the numbers are written in.
    private static let radix = 10

    public let major: Int
    public let minor: Int
    public let patch: Int

    /// The version `major.minor.patch`.
    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// The numbers of the version `text` spells in UTF-8. Throws at the first place where the text
    /// leaves the grammar, and reads nothing after it.
    public init(parsing text: some Sequence<UInt8>) throws(VersionFormatError) {
        var bytes = text.makeIterator()
        let major = try Self.number(.major, from: &bytes)
        guard major.end == Self.dot else {
            throw major.end == nil ? .missing(.minor) : .unexpectedByte(.major)
        }

        let minor = try Self.number(.minor, from: &bytes)
        guard minor.end == Self.dot else {
            throw minor.end == nil ? .missing(.patch) : .unexpectedByte(.minor)
        }

        let patch = try Self.number(.patch, from: &bytes)
        switch patch.end {
        case nil:
            break
        case Self.hyphen:
            try Self.checkSuffix(of: &bytes)
        case Self.dot:
            throw .extraPart
        default:
            throw .unexpectedByte(.patch)
        }

        self.init(major: major.value, minor: minor.value, patch: patch.value)
    }

    /// Whether this version is `required` or a later one: the numbers are compared in order, major
    /// first, and a later part counts only when the earlier ones are equal.
    public func isAtLeast(_ required: VersionNumber) -> Bool {
        if major != required.major {
            return major > required.major
        }

        if minor != required.minor {
            return minor > required.minor
        }

        return patch >= required.patch
    }

    /// Reads the digits of `part`, and returns their number and the byte after them, nil at the end
    /// of the text.
    private static func number<Bytes: IteratorProtocol<UInt8>>(
        _ part: VersionPart, from bytes: inout Bytes
    ) throws(VersionFormatError) -> (value: Int, end: UInt8?) {
        var value = 0
        var digitCount = 0

        while let byte = bytes.next() {
            guard let digit = Self.digit(byte) else {
                guard digitCount > 0 else {
                    throw byte == Self.dot ? .empty(part) : .unexpectedByte(part)
                }

                return (value, byte)
            }

            let shifted = value.multipliedReportingOverflow(by: radix)
            let added = shifted.partialValue.addingReportingOverflow(digit)
            guard !shifted.overflow, !added.overflow else {
                throw .overflow(part)
            }

            value = added.partialValue
            digitCount += 1
        }

        guard digitCount > 0 else {
            throw .empty(part)
        }

        return (value, nil)
    }

    /// Checks what follows the hyphen after the patch: one or more bytes, each a suffix byte.
    private static func checkSuffix<Bytes: IteratorProtocol<UInt8>>(
        of bytes: inout Bytes
    ) throws(VersionFormatError) {
        var isEmpty = true

        while let byte = bytes.next() {
            guard isSuffixByte(byte) else {
                throw .badSuffix
            }

            isEmpty = false
        }

        if isEmpty {
            throw .emptySuffix
        }
    }

    /// The value of the ASCII digit `byte`, or nil when it is not one.
    private static func digit(_ byte: UInt8) -> Int? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            Int(byte - UInt8(ascii: "0"))
        default:
            nil
        }
    }

    /// Whether `byte` may be part of a suffix: an ASCII letter, digit, dot or hyphen.
    private static func isSuffixByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), dot, hyphen:
            true
        default:
            false
        }
    }
}
