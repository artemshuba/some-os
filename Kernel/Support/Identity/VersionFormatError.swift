/// Why a text is not a version ``VersionNumber`` reads. Each case names the first place where the text
/// leaves the grammar `N.N.N` or `N.N.N-suffix`. The text is the system's own identity, so the only
/// thing to do about it is to fix `SystemIdentity.version` before the image is built.
public enum VersionFormatError: Error, Equatable {
    /// The part has no digits, as the minor version in `1..2`.
    case empty(VersionPart)

    /// The part holds a byte that is neither a digit nor the separator after it, as the major version
    /// in `-1.0.0` or the patch in `1.2.3+4`.
    case unexpectedByte(VersionPart)

    /// The part's digits name a number larger than `Int.max`.
    case overflow(VersionPart)

    /// The text ends before this part, as `1.2` before its patch.
    case missing(VersionPart)

    /// A fourth number follows the patch, as in `1.2.3.4`.
    case extraPart

    /// The hyphen after the patch is followed by nothing.
    case emptySuffix

    /// The suffix holds a byte other than an ASCII letter, digit, dot or hyphen.
    case badSuffix
}
