import SwiftOS

/// What a disk is: how many sectors it has, whether it may be written, and whether it can be told to
/// keep what it was given.
///
/// A disk answers with it (``BlockReply/geometry``). Whoever is to keep something on a disk looks at it
/// first: a disk that takes every write may still forget them all.
public struct BlockGeometry: Transferable, BitwiseCopyable {
    /// How many sectors of ``BlockRequest/sectorByteCount`` bytes the disk has.
    public let sectorCount: UInt64

    /// Whether the disk refuses writes.
    public let isReadOnly: Bool

    /// Whether the writes answered before a flush are durable once the flush is answered. A disk without
    /// this promises nothing of what it was given, and refuses flushes.
    public let flushes: Bool

    /// A disk of `sectorCount` sectors, which refuses writes when `isReadOnly` is true and makes them
    /// durable when `flushes` is.
    public init(sectorCount: UInt64, isReadOnly: Bool, flushes: Bool) {
        self.sectorCount = sectorCount
        self.isReadOnly = isReadOnly
        self.flushes = flushes
    }

    /// Whether `sectorCount` sectors from `sector` lie on the disk.
    public func holds(_ sectorCount: UInt64, from sector: UInt64) -> Bool {
        sector <= self.sectorCount && sectorCount <= self.sectorCount - sector
    }
}
