import TCP
import Transport
import someOS

/// What the servers ask of their streams, and what the connections give them.
extension Streams {
    /// Takes a request of the stream `tag`, with its page. A request that breaks the rules resets the
    /// connection, and ends the stream.
    mutating func receive(_ kind: StreamRequestKind, page: consuming PageBuffer?, for tag: StreamTag) {
        guard let seat = seat(of: tag) else {
            return
        }

        switch kind {
        case .read:
            guard seat.readPage == nil, let page else {
                return tearDown(seat, resetting: true)
            }

            seat.readPage = .some(page)
            read(seat)

        case .write(let count):
            guard seat.writePage == nil, !seat.isFinished, let page, count > 0, count <= page.byteCount else {
                return tearDown(seat, resetting: true)
            }

            seat.writePage = .some(page)
            seat.writeCount = count
            seat.writtenCount = 0
            write(seat)

        case .finish:
            guard seat.writePage == nil, !seat.isFinished else {
                return tearDown(seat, resetting: true)
            }

            seat.isFinished = true
            table.close(seat.connection)
            reply(.finished, to: seat)
        }
    }

    /// Ends the stream `tag`, which its server let go. One that the server did not finish is reset, so
    /// that its peer cannot take a cut stream for a whole one.
    mutating func closeStream(_ tag: StreamTag) {
        if let seat = seat(of: tag) {
            close(seat, resetting: !seat.isFinished)
        }
    }

    /// Has the stream of `id`, whose connection changed, take what came or what there is room for. One
    /// whose connection broke is over.
    mutating func serve(_ id: ConnectionID) {
        guard let seat = seats[id.place], seat.connection == id else {
            return
        }

        read(seat)

        guard isOpen(seat) else {
            return
        }

        write(seat)

        if isOpen(seat), table.state(of: id) == .closed, table.ending(of: id) != .finished {
            tearDown(seat, resetting: false)
        }
    }

    /// The stream that `tag` names, or nil when it is over.
    private func seat(of tag: StreamTag) -> StreamSeat? {
        guard let seat = seats[tag.place], seat.generation == tag.generation else {
            return nil
        }

        return seat
    }

    /// Whether `seat` is still the stream of its connection.
    private func isOpen(_ seat: StreamSeat) -> Bool {
        seats[seat.connection.place] === seat
    }

    /// Fills the page of the read under way, if anything has come.
    private mutating func read(_ seat: StreamSeat) {
        guard var page = seat.readPage.take() else {
            return
        }

        let id = seat.connection
        let outcome = page.withMutableBytes { bytes in table.read(from: id, into: &bytes) }

        switch outcome {
        case .bytes(let count):
            reply(.read(count), page: page, to: seat)

        case .empty:
            seat.readPage = .some(page)

        case .finished:
            reply(.ended, page: page, to: seat)

        case .broken:
            seat.readPage = .some(page)
            tearDown(seat, resetting: false)
        }
    }

    /// Gives the connection as much of the write under way as it has room for.
    private mutating func write(_ seat: StreamSeat) {
        guard let page = seat.writePage.take() else {
            return
        }

        let id = seat.connection
        let range = seat.writtenCount..<seat.writeCount
        let outcome = page.withBytes { bytes in table.write(bytes.extracting(range), to: id) }

        switch outcome {
        case .accepted(let count):
            seat.writtenCount += count

            if seat.writtenCount == seat.writeCount {
                reply(.written, page: page, to: seat)
            } else {
                seat.writePage = .some(page)
            }

        case .refused:
            seat.writePage = .some(page)
            tearDown(seat, resetting: false)
        }
    }

    /// Answers the server of `seat`, whose stream ends if the answer finds no room.
    private mutating func reply(_ kind: StreamReplyKind, page: consuming PageBuffer? = nil, to seat: StreamSeat) {
        guard seat.replies.offer(StreamReply(kind, page: page)) else {
            return tearDown(seat, resetting: true)
        }

        if kind == .ended {
            seat.hasReadEnd = true
        }

        // Both replies are now in the server's channel. TCP can finish acknowledging the
        // connection without waiting for the server to discard its handle.
        if seat.hasReadEnd && seat.isFinished {
            close(seat, resetting: false)
        }
    }

    /// Ends the stream of `seat` and tells its server: the pages of the requests under way come back,
    /// and the end follows. The connection is reset if `resetting`.
    private mutating func tearDown(_ seat: StreamSeat, resetting: Bool) {
        guard isOpen(seat) else {
            return
        }

        if let page = seat.readPage.take() {
            _ = seat.replies.offer(StreamReply(.returned(.read), page: page))
        }

        if let page = seat.writePage.take() {
            _ = seat.replies.offer(StreamReply(.returned(.write), page: page))
        }

        _ = seat.replies.offer(StreamReply(.broken))
        close(seat, resetting: resetting)
    }

    /// Gives the connection of `seat` back to the table, and forgets the stream. Its place is free once
    /// the connection is over.
    private mutating func close(_ seat: StreamSeat, resetting: Bool) {
        seats[seat.connection.place] = nil
        retire(seat.relay)

        if resetting {
            table.abort(seat.connection)
        }

        table.release(seat.connection)
    }
}
