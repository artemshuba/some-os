import Block
import SwiftOS

/// A client of the disk domain: it reads what the host wrote at the start of the disk, writes its
/// own bytes 512 KiB in, has the disk flush them, asks how large the disk is, and then for a read past its
/// end, which the disk must refuse. One buffer of its own goes to the disk and back each time, never copied.
///
/// Each request carries the only sender of an answer channel of its own: a disk that ends, or drops
/// the request, without answering closes that channel, and the scribe ends with a line instead of
/// waiting forever.
///
/// The host made the disk's image before the boot (`Tools/disk-image.py`) and checks it after: the
/// two sides compute the same bytes (``hostByte(at:)``, ``scribeByte(at:)``).
public enum Scribe: DomainProgram {
    public static let name: StaticString = "scribe"

    /// The pages of its allowance: its one buffer, 64 KiB.
    public static let allowancePages = 16

    /// The sector it writes from: 512 KiB into the disk, where the host wrote nothing.
    public static let writtenSector: UInt64 = 1024

    /// How many sectors before the disk's end its read past the end starts: fewer than its buffer has, so
    /// the first are there and the others are not.
    private static let sectorCountBeforeTheEnd: UInt64 = 8

    /// How many answers each request's answer channel holds: its one.
    private static let answerCapacity = 1

    /// The bytes of a kibibyte, in which its line counts.
    private static let kibibyte = 1024

    /// How far the host's bytes step from one offset to the next. `Tools/disk-image.py` uses
    /// the same.
    private static let hostStride = 7

    /// How far the scribe's bytes step from one offset to the next, a stride other than the host's.
    private static let scribeStride = 13

    /// What the scribe adds to each of its bytes, so that none of its sectors repeats the host's.
    private static let scribeBias = 0x5a

    public static func run(_ grant: borrowing ScribeGrant) async {
        do throws(ChannelError) {
            var buffer: PageBuffer

            do throws(PageError) {
                buffer = try grant.allowance.take(pages: allowancePages)
            } catch {
                await grant.console.write("could not take its buffer")
                return
            }

            let byteCount = buffer.byteCount

            // Read what the host wrote.
            let readAnswers = try makeChannel(of: BlockReply.self, capacity: answerCapacity)
            var reply = try await ask(
                grant.disk, .read(sector: 0, into: buffer, replyingOn: readAnswers.first), on: readAnswers.second)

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

            let writeAnswers = try makeChannel(of: BlockReply.self, capacity: answerCapacity)
            reply = try await ask(
                grant.disk, .write(sector: writtenSector, from: page, replyingOn: writeAnswers.first),
                on: writeAnswers.second)

            guard reply.result == .done, let written = reply.buffer.take() else {
                await grant.console.write("the disk did not write its bytes")
                return
            }

            let flushAnswers = try makeChannel(of: BlockReply.self, capacity: answerCapacity)
            let flushed =
                try await ask(grant.disk, .flush(replyingOn: flushAnswers.first), on: flushAnswers.second).result
                == .done

            await grant.console.write(
                readAsWritten && flushed
                    ? "read \(byteCount / kibibyte) KiB the host wrote, every byte as written, and wrote \(byteCount / kibibyte) KiB back"
                    : "read bytes that differ from the host's, or its write was not flushed")

            await grant.console.write(
                try await refusesAReadPastItsEnd(grant.disk, into: written)
                    ? "the disk refused a read past its end before its device saw it, and gave its buffer back"
                    : "the disk did not refuse a read past its end")
        } catch {
            await grant.console.write(
                error == .closed
                    ? "lost its disk: a channel to it closed before its answer came"
                    : "a channel to the disk failed")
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

    /// Asks `disk` how large it is, and then for what it does not hold, into `buffer`; returns whether it
    /// refused that, and gave the buffer back.
    private static func refusesAReadPastItsEnd(
        _ disk: borrowing Sender<BlockRequest>, into buffer: consuming PageBuffer
    ) async throws(ChannelError) -> Bool {
        let sizeAnswers = try makeChannel(of: BlockReply.self, capacity: answerCapacity)
        let measured = try await ask(disk, .measure(replyingOn: sizeAnswers.first), on: sizeAnswers.second)

        guard let geometry = measured.geometry, geometry.sectorCount > sectorCountBeforeTheEnd else {
            return false
        }

        let answers = try makeChannel(of: BlockReply.self, capacity: answerCapacity)
        var reply = try await ask(
            disk,
            .read(
                sector: geometry.sectorCount - sectorCountBeforeTheEnd, into: buffer, replyingOn: answers.first),
            on: answers.second)
        return reply.result == .outOfRange && reply.buffer.take() != nil
    }

    /// Sends `request` to `disk` and waits for its reply on `answers`, a channel of its own whose only
    /// sender the request carries: a disk that drops the request unanswered, or ends, closes it.
    private static func ask(
        _ disk: borrowing Sender<BlockRequest>,
        _ request: consuming BlockRequest,
        on answers: consuming Receiver<BlockReply>
    ) async throws(ChannelError) -> BlockReply {
        try await disk.send(request)
        return try await answers.receive()
    }

    /// Whether every byte of `bytes` is what `expected` gives for its offset.
    private static func holdsEveryByte(_ bytes: Span<UInt8>, of expected: (Int) -> UInt8) -> Bool {
        for index in bytes.indices where bytes[index] != expected(index) {
            return false
        }

        return true
    }
}
