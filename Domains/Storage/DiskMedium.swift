import Block
import StoreFormat
import SwiftOS

/// A run of a disk's blocks as what a store lies on.
///
/// Each request carries the only sender of an answer channel of its own, so a disk that ends closes it
/// and the store's call fails instead of waiting for ever.
struct DiskMedium: ~Copyable, StoreMedium {
    /// How many answers each request's answer channel holds: its one.
    private static let answerCapacity = 1

    /// Where the disk is asked.
    private let disk: Sender<BlockRequest>

    /// The pages the buffers come from.
    private let allowance: PageAllowance

    /// Which of the disk's blocks are the store's.
    private let extent: DiskExtent

    /// What is told how far a commit came.
    private let watch: CommitWatch

    var blockCount: Int { extent.blockCount }

    /// The blocks `extent` of `disk`, read and written through pages of `allowance`, whose commits `watch`
    /// follows.
    init(
        _ extent: DiskExtent,
        of disk: consuming Sender<BlockRequest>,
        allowance: consuming PageAllowance,
        watchedBy watch: CommitWatch
    ) {
        self.extent = extent
        self.disk = disk
        self.allowance = allowance
        self.watch = watch
    }

    func makeBuffer(blockCount: Int) throws(StoreFailure) -> DiskBuffer {
        do throws(PageError) {
            return DiskBuffer(try allowance.take(pages: blockCount))
        } catch {
            throw .medium
        }
    }

    func read(_ block: Int, into buffer: consuming DiskBuffer) async throws(StoreFailure) -> DiskBuffer {
        let answers = try Self.makeAnswers()
        return try await transfer(
            .read(sector: extent.sector(of: block), into: buffer.takePages(), replyingOn: answers.first),
            on: answers.second)
    }

    func write(_ buffer: consuming DiskBuffer, at block: Int) async throws(StoreFailure) -> DiskBuffer {
        // The first of the two copies: a commit that ends between them is as whole as one that ends after.
        let isSuperblock = block < StoreGeometry.publicationSlotCount

        if isSuperblock {
            await watch.reach(.beforeSuperblock)
        }

        let answers = try Self.makeAnswers()
        return try await transfer(
            .write(sector: extent.sector(of: block), from: buffer.takePages(), replyingOn: answers.first),
            on: answers.second,
            reaching: isSuperblock ? .superblockQueued : nil)
    }

    func flush() async throws(StoreFailure) {
        await watch.reach(.beforeFlush)
        let answers = try Self.makeAnswers()
        _ = try await ask(.flush(replyingOn: answers.first), on: answers.second)
    }

    /// A channel for the one answer to one request.
    private static func makeAnswers() throws(StoreFailure) -> Pair<Sender<BlockReply>, Receiver<BlockReply>> {
        do throws(ChannelError) {
            return try makeChannel(of: BlockReply.self, capacity: answerCapacity)
        } catch {
            throw .medium
        }
    }

    /// Has the disk do `request`, a read or a write, and returns the buffer it gives back. A commit comes
    /// to `point` once the request is sent.
    private func transfer(
        _ request: consuming BlockRequest,
        on answers: consuming Receiver<BlockReply>,
        reaching point: StorageFault? = nil
    ) async throws(StoreFailure) -> DiskBuffer {
        var reply = try await ask(request, on: answers, reaching: point)

        guard let pages = reply.buffer.take() else {
            throw .medium
        }

        return DiskBuffer(pages)
    }

    /// Sends `request` to the disk and waits for its answer on `answers`, which must say it is done. A
    /// commit comes to `point` between the two.
    private func ask(
        _ request: consuming BlockRequest,
        on answers: consuming Receiver<BlockReply>,
        reaching point: StorageFault? = nil
    ) async throws(StoreFailure) -> BlockReply {
        do throws(ChannelError) {
            try await disk.send(request)

            if let point {
                await watch.reach(point)
            }

            let reply = try await answers.receive()

            if reply.result == .done {
                return reply
            }
        } catch {
            throw .medium
        }

        throw .medium
    }
}
