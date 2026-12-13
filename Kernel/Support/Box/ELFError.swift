/// Why a program's bytes are not an ELF executable a box can run (``ELFImage``).
public enum ELFError: Error, Equatable, Sendable {
    /// A header or a segment's bytes lie past the end of the file.
    case truncated

    /// The file does not start with the ELF magic.
    case notELF

    /// Not 64-bit, not little-endian, or not version 1 of the format, or its headers have another
    /// size.
    case unsupportedFormat

    /// Built for another machine than AArch64.
    case notAArch64

    /// A relocatable object or a shared object, not an executable.
    case notExecutable

    /// It asks for a dynamic linker or dynamic linking, which no box has.
    case needsDynamicLinking

    /// No segment to load.
    case noSegments

    /// A segment lies, in part or whole, outside the program's area of the box.
    case segmentOutsideArea

    /// A segment does not start at the start of a page.
    case misalignedSegment

    /// A segment has more file bytes than memory bytes.
    case segmentLargerInFile

    /// A segment shares a page with the one before it, or lies below it.
    case overlappingSegments

    /// A segment is both writable and executable, which no box page may be.
    case writableAndExecutable

    /// The entry point lies outside every executable segment.
    case entryOutsideCode

    /// What went wrong, in words for the line that reports it.
    public var reason: StaticString {
        switch self {
        case .truncated: "the program is shorter than its headers say"
        case .notELF: "not an ELF file"
        case .unsupportedFormat: "not a 64-bit little-endian ELF file of version 1"
        case .notAArch64: "not built for AArch64"
        case .notExecutable: "not an executable"
        case .needsDynamicLinking: "it needs dynamic linking"
        case .noSegments: "no segment to load"
        case .segmentOutsideArea: "a segment outside the box's program area"
        case .misalignedSegment: "a segment that does not start on a page"
        case .segmentLargerInFile: "a segment with more bytes in the file than in memory"
        case .overlappingSegments: "segments that share a page or are out of order"
        case .writableAndExecutable: "a segment is both writable and executable"
        case .entryOutsideCode: "an entry point outside its code"
        }
    }
}
