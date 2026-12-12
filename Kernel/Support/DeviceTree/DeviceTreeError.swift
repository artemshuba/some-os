/// Why a blob is not a device tree the kernel can read.
///
/// Thrown by ``DeviceTree/init(_:)`` before any of the blob is trusted. Nothing was read from the
/// tree, so the caller either stops with ``reason`` or goes on without a device tree. The cases
/// follow the order of the checks; the format's facts are those of the Devicetree Specification,
/// release v0.4, chapter 5.
public enum DeviceTreeError: Error, Equatable {
    /// The source holds fewer bytes than the 40-byte header (DTSpec v0.4, section 5.2).
    case truncatedHeader(byteCount: Int)

    /// The first word is not `0xd00dfeed`, so the source is not a flattened device tree at all
    /// (DTSpec v0.4, section 5.2, `magic`).
    case wrongMagic(found: UInt32)

    /// Version 17 falls outside the range from `last_comp_version` to `version`
    /// (DTSpec v0.4, sections 5.1 and 5.2).
    case unsupportedVersion(lastCompatibleVersion: UInt32)

    /// The header's `totalsize` is larger than the source: the blob would run past the memory it
    /// was handed in (DTSpec v0.4, section 5.2).
    case sizeBeyondSource(totalByteCount: Int, availableByteCount: Int)

    /// The structure block or the strings block does not lie inside the blob after its header, or
    /// the structure block does not start and end on a 4-byte boundary (DTSpec v0.4, sections 5.2,
    /// 5.4 and 5.6).
    case blockOutsideBlob

    /// The structure and strings blocks share bytes (DTSpec v0.4, Figure 5.1).
    case overlappingBlocks

    /// The token at `byteOffset` from the start of the blob breaks the structure block's rules: an
    /// unknown token, a name or a value that runs out of its block, a property outside every node
    /// or after a child of its node, a node that is not closed or closed twice, a second root, or a
    /// missing or misplaced end token (DTSpec v0.4, section 5.4).
    case malformedStructure(byteOffset: Int)

    /// Nodes nest deeper than the reader accepts: the root and fifteen levels below it.
    case nestingTooDeep

    /// The violated expectation, in words for a panic message.
    public var reason: StaticString {
        switch self {
        case .truncatedHeader:
            "the device tree is shorter than its header"
        case .wrongMagic:
            "the device tree does not start with its magic number"
        case .unsupportedVersion:
            "the device tree's format is not compatible with version 17"
        case .sizeBeyondSource:
            "the device tree says it is larger than the memory it was found in"
        case .blockOutsideBlob:
            "a block of the device tree lies outside the blob"
        case .overlappingBlocks:
            "the device tree structure overlaps its strings"
        case .malformedStructure:
            "the device tree's structure block is malformed"
        case .nestingTooDeep:
            "the device tree nests deeper than the reader accepts"
        }
    }
}
