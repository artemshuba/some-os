import ArchAssembly
import Support

/// A box's registers while it is not running: the box frame of `include/BoxFrame.h`, in memory of
/// its own.
///
/// `arch_run_box` loads the box from it and `box_exit` stores the box back into it; between runs the
/// box's thread reads a call's number and arguments here and writes the result. The box never sees
/// this memory: it is kernel heap, not mapped at EL0.
///
/// - Context: Thread, the box's own.
@safe
public final class BoxRegisters {
    /// How many general-purpose registers the frame holds: x0 to x30.
    public static let generalCount = 31

    /// The frame's alignment: its SIMD registers are stored as 16-byte elements at 16-byte offsets.
    private static let frameAlignment = 16

    /// The bytes of one general-purpose register.
    private static let wordByteCount = MemoryLayout<UInt64>.size

    /// The frame's memory, `BOX_FRAME_SIZE` bytes.
    private let frame: UnsafeMutableRawPointer

    /// Where the box was stopped, or will start: `ELR_EL1` of the frame.
    public var programCounter: UInt64 {
        word(at: BOX_FRAME_PROGRAM_COUNTER)
    }

    /// The frame's address, for `arch_run_box`.
    var frameAddress: UInt64 {
        unsafe UInt64(UInt(bitPattern: frame))
    }

    /// `ESR_EL1` when the box last stopped on a synchronous exception.
    var syndrome: UInt64 {
        word(at: BOX_FRAME_SYNDROME)
    }

    /// `FAR_EL1` when the box last stopped on a synchronous exception.
    var faultAddress: UInt64 {
        word(at: BOX_FRAME_FAULT_ADDRESS)
    }

    /// A frame of zeroes, which starts the box at `entry` with its stack pointer at `stackTop`: every
    /// other register zero, PSTATE EL0 with every interrupt class unmasked, and the floating-point
    /// control at its reset meaning, round to nearest.
    public init(entry: VirtualAddress, stackTop: VirtualAddress) {
        unsafe frame = UnsafeMutableRawPointer.allocate(byteCount: Int(BOX_FRAME_SIZE), alignment: Self.frameAlignment)
        unsafe frame.initializeMemory(as: UInt8.self, repeating: 0, count: Int(BOX_FRAME_SIZE))
        setWord(at: BOX_FRAME_PROGRAM_COUNTER, to: entry.rawValue)
        setWord(at: BOX_FRAME_STACK_POINTER, to: stackTop.rawValue)
    }

    deinit {
        unsafe frame.deallocate()
    }

    /// General-purpose register `index`, x0 to x30.
    public subscript(general index: Int) -> UInt64 {
        get {
            precondition(index >= 0 && index < Self.generalCount, "a general-purpose register is x0 to x30")
            return word(at: BOX_FRAME_GENERAL + Int32(index * Self.wordByteCount))
        }
        set {
            precondition(index >= 0 && index < Self.generalCount, "a general-purpose register is x0 to x30")
            setWord(at: BOX_FRAME_GENERAL + Int32(index * Self.wordByteCount), to: newValue)
        }
    }

    /// The word at `offset` of the frame.
    private func word(at offset: Int32) -> UInt64 {
        unsafe frame.load(fromByteOffset: Int(offset), as: UInt64.self)
    }

    /// Writes the word at `offset` of the frame.
    private func setWord(at offset: Int32, to value: UInt64) {
        unsafe frame.storeBytes(of: value, toByteOffset: Int(offset), as: UInt64.self)
    }
}
