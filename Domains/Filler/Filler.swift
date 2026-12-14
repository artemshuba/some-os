import SwiftOS

/// A typed domain that passes one page buffer back and forth with the checker: it takes the buffer
/// from its allowance, writes every byte, passes it, and checks every byte the checker wrote when it
/// comes back. Then it gives the buffer to the kernel, which checks it is the one it gave; tries to
/// take more pages than its allowance has left; and ends with a buffer queued in a channel nobody
/// reads, which the kernel must take back.
public enum Filler: DomainProgram {
    /// What the filler leaves behind: a channel with a buffer queued in it, and a channel nobody
    /// sends on, kept by a task that waits on the second.
    private final class Leftovers: Sendable {
        /// The receiver of the channel the buffer is queued in.
        let queue: Receiver<PageBuffer>

        /// The ends of the channel the task waits on.
        let silence: Pair<Sender<Int>, Receiver<Int>>

        init(queue: consuming Receiver<PageBuffer>, silence: consuming Pair<Sender<Int>, Receiver<Int>>) {
            self.queue = queue
            self.silence = silence
        }

        /// Waits for a number nobody sends.
        func waitForever() async {
            _ = try? await silence.second.receive()
        }
    }

    public static let name: StaticString = "filler"

    /// The pages of its allowance: twice its buffer, so that a second buffer fits only once the
    /// first is dropped, and a third does not.
    public static let allowancePages = 8

    /// The pages of the buffer it passes: 16 KiB.
    private static let bufferPages = 4

    /// The size of a page, which the kernel's buffer reports.
    private static let pageByteCount = 4096

    /// How many passes the buffer makes, both ways together: the filler makes the even ones.
    private static let passes = 100

    public static func run(_ grant: borrowing FillerGrant) async {
        await grant.console.write(
            await passBuffer(grant)
                ? "passed 16 KiB of zeroed pages to the checker and back \(passes / 2) times, every byte as written"
                : "found a byte it did not expect, or lost the buffer")
        await grant.console.write(
            refusesPastItsAllowance(grant.allowance)
                ? "was refused past its allowance; a buffer it dropped gave its pages back, zeroed again"
                : "took more than its allowance, or a dropped buffer kept its pages or bytes")
        await leaveABufferQueued(grant.allowance)
        await grant.console.write("ends with a buffer queued in a channel nobody reads")
    }

    /// Takes the buffer, makes the passes with the checker, and gives the buffer to the kernel;
    /// returns whether it came zeroed and the right size, and every byte came back as written.
    private static func passBuffer(_ grant: borrowing FillerGrant) async -> Bool {
        do throws(PageError) {
            var buffer = try grant.allowance.take(pages: bufferPages)
            var asWritten = buffer.byteCount == bufferPages * pageByteCount && isZeroed(buffer)

            do throws(ChannelError) {
                for pass in stride(from: 0, to: passes, by: 2) {
                    write(&buffer, for: pass)
                    try await grant.toChecker.send(buffer)
                    buffer = try await grant.fromChecker.receive()
                    asWritten = asWritten && holds(buffer, writtenFor: pass + 1)
                }

                try await grant.toKernel.send(buffer)
                return asWritten
            } catch {
                return false
            }
        } catch {
            return false
        }
    }

    /// Takes a buffer as large as what is left, checks that one page more is refused, writes the
    /// buffer and drops it, and takes it again; returns whether each went as it should, the buffer
    /// taken again zeroed.
    private static func refusesPastItsAllowance(_ allowance: borrowing PageAllowance) -> Bool {
        do throws(PageError) {
            // The buffer given to the kernel still counts: half the allowance is left.
            var rest = try allowance.take(pages: allowancePages - bufferPages)

            do throws(PageError) {
                _ = try allowance.take(pages: 1)
                return false
            } catch {
                guard error == .allowanceExhausted else {
                    return false
                }
            }

            // Written all over before it goes: the pages, most likely the same frames, must come back
            // zeroed.
            write(&rest, for: 0)
            _ = consume rest
            return isZeroed(try allowance.take(pages: allowancePages - bufferPages))
        } catch {
            return false
        }
    }

    /// Takes a buffer and queues it in a channel of its own, then starts a task that keeps both ends
    /// and waits on another channel nobody sends on, and lets it begin waiting. The filler then
    /// finishes with the task still waiting: its end must close the channels and give the queued
    /// buffer's pages back.
    private static func leaveABufferQueued(_ allowance: borrowing PageAllowance) async {
        let buffer: PageBuffer

        do throws(PageError) {
            buffer = try allowance.take(pages: bufferPages)
        } catch {
            return
        }

        do throws(ChannelError) {
            let queue = try makeChannel(of: PageBuffer.self, capacity: 1)
            let queueSender = queue.first
            try await queueSender.send(buffer)

            let left = Leftovers(queue: queue.second, silence: try makeChannel(of: Int.self, capacity: 1))
            Task { await left.waitForever() }
        } catch {
            return
        }

        await Task.yield()
    }

    /// The byte at `index` of the buffer as it is written for `pass`: the rule the checker shares.
    private static func byte(at index: Int, for pass: Int) -> UInt8 {
        UInt8(truncatingIfNeeded: index &* 7 &+ pass)
    }

    /// Whether every byte of `buffer` is zero.
    private static func isZeroed(_ buffer: borrowing PageBuffer) -> Bool {
        buffer.withBytes { bytes in
            for index in bytes.indices where bytes[index] != 0 {
                return false
            }

            return true
        }
    }

    /// Whether every byte of `buffer` is as written for `pass`.
    private static func holds(_ buffer: borrowing PageBuffer, writtenFor pass: Int) -> Bool {
        buffer.withBytes { bytes in
            for index in bytes.indices where bytes[index] != byte(at: index, for: pass) {
                return false
            }

            return true
        }
    }

    /// Writes every byte of `buffer` for `pass`.
    private static func write(_ buffer: inout PageBuffer, for pass: Int) {
        buffer.withMutableBytes { bytes in
            for index in bytes.indices {
                bytes[index] = byte(at: index, for: pass)
            }
        }
    }
}
