import TCP

/// The echo service (RFC 862): each connection gets back what it sent, and is closed once its peer has
/// closed.
extension ConnectionTable {
    /// Sees to every new connection to `port`, and to every one that something has happened to. `buffer`
    /// holds bytes on their way back.
    mutating func echoChanges(on port: UInt16, through buffer: inout MutableSpan<UInt8>) {
        while let connection = accept(on: port) ?? nextChange() {
            echo(connection, through: &buffer)
        }
    }

    /// Looking for a segment can time out a connection without sending anything. Return its
    /// place to the table before the service sleeps or accepts another frame.
    mutating func nextEchoDestination(now: TransportInstant, through buffer: inout MutableSpan<UInt8>) -> UInt32? {
        while true {
            let destination = nextDestination(now: now)
            guard let connection = nextChange() else { return destination }

            echo(connection, through: &buffer)
        }
    }

    /// Moves what has come on `connection` to what it sends, and gives the connection back at its end.
    ///
    /// Only as much is read as can be written. So a peer that does not read its echo finds the window
    /// closed, and holds no more than its own buffers.
    private mutating func echo(_ connection: ConnectionID, through buffer: inout MutableSpan<UInt8>) {
        while state(of: connection) != .closed {
            let room = writableByteCount(of: connection)

            guard room > 0 else {
                return
            }

            switch read(from: connection, atMost: room, into: &buffer) {
            case .bytes(let count):
                _ = write(buffer.span.extracting(0..<count), to: connection)

            case .empty:
                return

            case .finished, .broken:
                release(connection)
                return
            }
        }

        release(connection)
    }
}
