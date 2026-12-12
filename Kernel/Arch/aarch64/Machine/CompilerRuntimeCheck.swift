import ArchAssembly

/// Checks the memory routines the compiler calls on its own: `memset`, `memcpy` and `memmove`.
///
/// The compiler decides when it calls them, so no kernel code can be relied on to exercise each
/// one. This calls each, through a second name the compiler does not recognize, on a few bytes of
/// its own stack, and compares the result with what the routine must have written.
///
/// - Context: Early boot. Uses 32 bytes of its own stack frame and nothing else.
enum CompilerRuntimeCheck {
    /// The size of the scratch memory in bytes: four 64-bit words.
    private static let scratchByteCount = 32

    /// The size of each copy in bytes: half of the scratch memory, so a copy fits beside its
    /// source.
    private static let copyByteCount = 16

    /// How far the overlapping moves shift their bytes, less than a copy's size so source and
    /// destination overlap.
    private static let overlapShift = 4

    /// The byte the fill writes: neither zero nor any byte of the counting pattern.
    private static let fillByte: UInt8 = 0xa5

    /// Whether all three routines gave the right bytes.
    static func passes() -> Bool {
        var scratch: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)

        return withUnsafeMutableBytes(of: &scratch) { bytes in
            guard bytes.count == scratchByteCount else {
                return false
            }

            // Valid because `bytes` covers `scratch`, 32 bytes of this function's frame, for the
            // duration of the closure, and every offset and count the steps use stays inside them.
            return unsafe fillLeavesTheLastByte(bytes) && copyCopies(bytes) && moveUpCopiesBackwards(bytes)
                && moveDownCopiesForwards(bytes)
        }
    }

    /// Fills all but the last byte, which must stay zero.
    ///
    /// - Safety: `bytes` covers `scratchByteCount` bytes of writable memory.
    private static func fillLeavesTheLastByte(_ bytes: UnsafeMutableRawBufferPointer) -> Bool {
        let lastIndex = scratchByteCount - 1
        _ = unsafe arch_runtime_fill(bytes.baseAddress, Int32(fillByte), UInt(lastIndex))

        for index in 0..<lastIndex where unsafe bytes[index] != fillByte {
            return false
        }

        return unsafe bytes[lastIndex] == 0
    }

    /// Writes a counting pattern into the first half and copies it to the second.
    ///
    /// - Safety: `bytes` covers `scratchByteCount` bytes of writable memory.
    private static func copyCopies(_ bytes: UnsafeMutableRawBufferPointer) -> Bool {
        for index in 0..<copyByteCount {
            unsafe bytes[index] = UInt8(index)
        }

        _ = unsafe arch_runtime_copy(
            bytes.baseAddress?.advanced(by: copyByteCount), bytes.baseAddress, UInt(copyByteCount))
        return unsafe holdsCountingPattern(bytes, at: copyByteCount)
    }

    /// Moves the pattern up over itself, which is right only when the routine copies from the last
    /// byte down.
    ///
    /// - Safety: `bytes` covers `scratchByteCount` bytes of writable memory.
    private static func moveUpCopiesBackwards(_ bytes: UnsafeMutableRawBufferPointer) -> Bool {
        _ = unsafe arch_runtime_move(
            bytes.baseAddress?.advanced(by: overlapShift), bytes.baseAddress, UInt(copyByteCount))
        return unsafe holdsCountingPattern(bytes, at: overlapShift)
    }

    /// Moves the pattern back down over itself, which is right only when the routine copies from
    /// the first byte up.
    ///
    /// - Safety: `bytes` covers `scratchByteCount` bytes of writable memory.
    private static func moveDownCopiesForwards(_ bytes: UnsafeMutableRawBufferPointer) -> Bool {
        _ = unsafe arch_runtime_move(
            bytes.baseAddress, bytes.baseAddress?.advanced(by: overlapShift), UInt(copyByteCount))
        return unsafe holdsCountingPattern(bytes, at: 0)
    }

    /// Whether the `copyByteCount` bytes from `offset` on count up from zero.
    ///
    /// - Safety: `bytes` covers `scratchByteCount` bytes of writable memory.
    private static func holdsCountingPattern(_ bytes: UnsafeMutableRawBufferPointer, at offset: Int) -> Bool {
        for index in 0..<copyByteCount where unsafe bytes[offset + index] != UInt8(index) {
            return false
        }

        return true
    }
}
