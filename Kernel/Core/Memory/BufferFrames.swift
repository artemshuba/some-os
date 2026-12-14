import Support

/// The kernel's side of a page buffer: its run of page frames, which stay where they are however
/// often the buffer moves, until its slot closes.
///
/// - Context: Thread, as kernel code.
final class BufferFrames {
    /// Where the buffer's bytes start: its first frame, mapped at its own address.
    let start: UInt

    /// The size of the buffer in bytes.
    let byteCount: Int

    /// Which buffer of its account this is, counting from 1 in the order they were taken.
    let number: Int

    /// The account the buffer's pages count against.
    let account: PageAccount

    /// Whether a device may read or write the frames: from the buffer's submission until its domain
    /// takes it back from the device, or from its attachment until its slot closes, and in both
    /// cases until the device is reset.
    var isInFlight = false

    /// The port of the device the buffer is attached to, which may read it until it is reset; nil
    /// when it is not attached.
    var attachment: VirtioPort?

    /// The frames, until they go back.
    private var run: PageFrameRun?

    /// The record of `run`, buffer `number` of `account`.
    init(_ run: consuming PageFrameRun, number: Int, takenFrom account: PageAccount) {
        start = UInt(run.first.rawValue)
        byteCount = run.count << PageGeometry.pageShift
        self.number = number
        self.account = account
        self.run = consume run
    }

    /// Gives the frames back to the kernel and their pages to the account, once: the buffer's slot
    /// closed. Traps when a device may still write them (invariant 24).
    func release() {
        precondition(!isInFlight, "a buffer's frames went back while a device could still write them")

        guard let run = run.take() else {
            return
        }

        account.giveBack(pages: run.count)
        KernelHeap.returnBufferPages(run)
    }
}
