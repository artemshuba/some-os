import Block
import SwiftOS

/// A client of the disk domain: it reads what the host wrote at the start of the disk, writes its
/// own bytes halfway in, has the disk flush them, and asks for a read past the disk's end, which the
/// disk must refuse. One buffer of its own goes to the disk and back each time, never copied.
///
/// The host made the disk's image before the boot (`Tools/make-disk.py`) and checks it after: the
/// two sides compute the same bytes (``hostByte(at:)``, ``scribeByte(at:)``).
public enum Scribe: DomainProgram {
    public static let name: StaticString = "scribe"

    /// The pages of its allowance: its one buffer, 64 KiB.
    public static let allowancePages = 16

    /// The sector it writes from: 512 KiB into the disk, where the host wrote nothing.
    public static let writtenSector: UInt64 = 1024

    /// A sector its read past the end starts from: the disk has 2048 sectors, 1 MiB, so a buffer of
    /// 128 sectors from here reaches 120 sectors past its end.
    private static let pastTheEndSector: UInt64 = 2040

    /// How many answers the answer channel holds: one, as it waits for each.
    private static let answerCapacity = 1

    /// The bytes of a kibibyte, in which its line counts.
    private static let kibibyte = 1024

    /// How far the host's bytes step from one offset to the next. `Tools/make-disk.py` and
    /// `Tests/Boot/check-disk.py` use the same.
    private static let hostStride = 7

    /// How far the scribe's bytes step from one offset to the next, a stride other than the host's.
    private static let scribeStride = 13

    /// What the scribe adds to each of its bytes, so that none of its sectors repeats the host's.
    private static let scribeBias = 0x5a

    public static func run(_ grant: borrowing ScribeGrant) async {
        do throws(ChannelError) {
            let answers = try makeChannel(of: BlockReply.self, capacity: answerCapacity)
            let answerSender = answers.first
            let answerReceiver = answers.second
            var buffer: PageBuffer

            do throws(PageError) {
                buffer = try grant.allowance.take(pages: allowancePages)
            } catch {
                await grant.console.write("could not take its buffer")
                return
            }

            let byteCount = buffer.byteCount

            // Read what the host wrote.
            try await grant.disk.send(.read(sector: 0, into: buffer, replyingOn: try answerSender.duplicate()))
            var reply = try await answerReceiver.receive()

            guard reply.result == .done, var page = reply.buffer.take() else {
                await grant.console.write("the disk did not read the host's bytes")
                return
            }

            let readAsWritten = page.withBytes { bytes in holdsEveryByte(bytes, of: hostByte(at:)) }

            // Write its own, and have the disk make them durable.
            page.withMutableBytes { bytes in
                for index in bytes.indices {
                    bytes[index] = scribeByte(at: index)
                }
            }

            try await grant.disk.send(
                .write(sector: writtenSector, from: page, replyingOn: try answerSender.duplicate()))
            reply = try await answerReceiver.receive()

            guard reply.result == .done, let written = reply.buffer.take() else {
                await grant.console.write("the disk did not write its bytes")
                return
            }

            try await grant.disk.send(.flush(replyingOn: try answerSender.duplicate()))
            let flushed = try await answerReceiver.receive().result == .done

            await grant.console.write(
                readAsWritten && flushed
                    ? "read \(byteCount / kibibyte) KiB the host wrote, every byte as written, and wrote \(byteCount / kibibyte) KiB back"
                    : "read bytes that differ from the host's, or its write was not flushed")

            // Ask for what the disk does not hold.
            try await grant.disk.send(
                .read(sector: pastTheEndSector, into: written, replyingOn: try answerSender.duplicate()))
            reply = try await answerReceiver.receive()
            let refused = reply.result == .outOfRange && reply.buffer.take() != nil

            await grant.console.write(
                refused
                    ? "the disk refused a read past its end before its device saw it, and gave its buffer back"
                    : "the disk did not refuse a read past its end")
        } catch {
            await grant.console.write("a channel to the disk failed")
        }
    }

    /// The byte the host wrote `offset` bytes into the disk: each sector's bytes in a run of their
    /// own, so a sector read from the wrong place shows.
    public static func hostByte(at offset: Int) -> UInt8 {
        UInt8(truncatingIfNeeded: offset &* hostStride &+ offset / BlockRequest.sectorByteCount)
    }

    /// The byte the scribe writes `offset` bytes into its buffer, which the host finds at
    /// ``writtenSector`` after the boot.
    public static func scribeByte(at offset: Int) -> UInt8 {
        UInt8(truncatingIfNeeded: offset &* scribeStride &+ offset / BlockRequest.sectorByteCount &+ scribeBias)
    }

    /// Whether every byte of `bytes` is what `expected` gives for its offset.
    private static func holdsEveryByte(_ bytes: Span<UInt8>, of expected: (Int) -> UInt8) -> Bool {
        for index in bytes.indices where bytes[index] != expected(index) {
            return false
        }

        return true
    }
}
