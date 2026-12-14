import Drivers
import Support
import SwiftOS

/// A virtio device, as the kernel holds it for a driver domain: its transport, the page of its
/// queue's rings, its line, and the buffers the domain gave it and has not taken back.
///
/// The domain gives a buffer up when it submits it: the buffer's slot moves to the kernel, and the
/// kernel writes the buffer's frames into a descriptor. It moves back when the domain collects the
/// buffer after the device returned it. A buffer the domain never collects stays here, and goes back
/// to the pool only after the device was reset, so a device never writes a frame the pool gave out
/// again (invariant 24).
///
/// The line wakes the domain's tasks waiting for a buffer back: the kernel serves the device, the
/// interrupt's causes and the used ring, in thread context, when a task collects.
///
/// - Context: Thread, as kernel code.
final class VirtioPort {
    /// A buffer the device was given, which the domain has not taken back.
    private struct Request {
        /// The kernel's number for it, unique on this port.
        let number: UInt64

        /// The descriptor that carries it.
        let descriptor: UInt16

        /// Its slot, which the kernel holds meanwhile.
        let slot: SlotID

        /// Its frames.
        let frames: BufferFrames

        /// How many bytes the device wrote into it, once the device has returned it.
        var writtenByteCount: Int?
    }

    /// The pages the queue's rings take.
    private static let ringPageCount = SplitQueue.ringsByteCount >> PageGeometry.pageShift

    /// The device's line.
    let line: DeviceLine

    /// How many buffers went back to the pool from here, after a reset, not collected.
    private(set) var buffersTakenBack = 0

    /// The device's registers.
    private let transport: VirtioTransport

    /// The queue's rings, and the driver's count of them.
    private var queue: SplitQueue

    /// The page the rings are in, until the port goes.
    private var rings: PageFrameRun?

    /// The buffers the device holds, or returned and the domain has not collected, oldest first.
    private var requests: [Request] = []

    /// Whether the device is set up; false after a reset, until the next submission sets it up.
    private var isLive = false

    /// The number of the next request.
    private var nextNumber: UInt64 = 1

    /// Whether the port holds nothing: no buffer, the device reset, and its line at rest. Every port
    /// is when no domain holds it.
    var isQuiet: Bool {
        requests.isEmpty && transport.isReset && line.isAtRest
    }

    /// Takes `device` for driver domains: a page for its rings, its line adopted, and the device set
    /// up over them. Panics when the device refuses, or there is no page.
    init(_ device: consuming VirtioDomainDevice) {
        guard let rings = KernelHeap.takeBufferPages(Self.ringPageCount) else {
            panic("there is no page for a virtio device's rings")
        }

        // Valid for the queue's contract: the page is the port's alone until its last reset, in
        // `deinit`, and RAM is mapped at its own address.
        guard
            let queue = SplitQueue(
                ringsAt: UInt(rings.first.rawValue), deviceMaximum: device.transport.queueSizeMaximum())
        else {
            panic(VirtioSetupError.queueUnavailable.reason)
        }

        transport = device.transport
        line = DeviceLine(adopting: device.line)
        self.queue = queue
        self.rings = consume rings
        bringUp()
    }

    deinit {
        transport.reset()

        if let rings = rings.take() {
            KernelHeap.returnBufferPages(rings)
        }
    }

    // MARK: - The driver's operations

    /// Gives `frames`, the buffer of `slot`, which `holder` holds, to the device to write when
    /// `deviceWrites`, else to read, and tells the device; returns the request's number, or nil when
    /// the queue has no room. The slot is the kernel's from then on.
    func submit(_ frames: BufferFrames, of slot: SlotID, heldBy holder: SlotHolder, deviceWrites: Bool) -> UInt64? {
        if !isLive {
            bringUp()
        }

        guard
            let descriptor = queue.offer(
                UInt64(frames.start), byteCount: UInt32(frames.byteCount), deviceWrites: deviceWrites)
        else {
            return nil
        }

        DomainRegistry.move(slot, from: holder, to: .kernel)
        frames.isInFlight = true

        let number = nextNumber
        nextNumber += 1
        requests.append(Request(number: number, descriptor: descriptor, slot: slot, frames: frames))
        transport.notify()
        return number
    }

    /// Hands request `number`'s buffer back to `holder` when the device has returned it; else arms
    /// the line, for the caller to wait. `.closed` when the port holds no such request.
    func collect(_ number: UInt64, for holder: SlotHolder) -> VirtioCollect {
        serveDevice()

        guard let index = requests.firstIndex(where: { $0.number == number }) else {
            return .closed
        }

        guard let written = requests[index].writtenByteCount else {
            line.arm()
            return .waiting
        }

        let request = requests.remove(at: index)
        request.frames.isInFlight = false
        DomainRegistry.move(request.slot, from: .kernel, to: holder)

        return .used(
            slot: SlotName(request.slot), base: request.frames.start, byteCount: request.frames.byteCount,
            writtenByteCount: written)
    }

    // MARK: - The kernel's

    /// Forgets `holder`'s waiting tasks as it ends a life, and disables the line. The buffers stay
    /// with the device: the slot is closed next, or lent to the next life.
    func holderEnded(_ holder: SlotHolder) {
        line.reset(droppingWaitersOf: holder)
    }

    /// Returns the port to quiet as its slot closes: disables the line and wakes its waiting tasks,
    /// resets the device, then gives every buffer it still holds back to the pool.
    func close() {
        line.close()
        transport.reset()
        isLive = false

        let held = requests
        requests = []

        for request in held {
            takeBack(request)
        }
    }

    /// Sets the device up again over cleared rings. Panics when the device refuses what it accepted
    /// before.
    private func bringUp() {
        queue.restart()

        do {
            try transport.bringUp(queue)
        } catch {
            panic(error.reason)
        }

        isLive = true
    }

    /// Serves the device: takes the line's interrupt, acknowledges its causes so that a later one
    /// raises the line again, then records each buffer the used ring returned. In that order, so a
    /// buffer the device returns after the scan interrupts anew.
    private func serveDevice() {
        _ = line.take()
        transport.acknowledgeInterrupt()

        while let used = queue.takeUsed() {
            guard
                let index = requests.firstIndex(where: {
                    $0.descriptor == used.descriptor && $0.writtenByteCount == nil
                })
            else {
                panic("a virtio device returned a buffer it was not given")
            }

            requests[index].writtenByteCount = min(Int(used.writtenByteCount), requests[index].frames.byteCount)
        }
    }

    /// Gives `request`'s buffer back to the pool by closing its slot: only once the device is reset,
    /// so it writes the buffer no more.
    private func takeBack(_ request: Request) {
        precondition(transport.isReset, "a buffer went back while its device could still write it")
        request.frames.isInFlight = false
        DomainRegistry.close(request.slot, heldBy: .kernel)
        buffersTakenBack += 1
    }
}
