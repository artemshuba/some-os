import TCP
import Transport
import someOS

/// What the service keeps of a stream that a server accepted: its connection, where its answers go,
/// the relay of its requests, and the pages of the requests under way.
final class StreamSeat {
    let connection: ConnectionID
    let generation: UInt32
    let replies: Sender<StreamReply>
    let relay: Task<Void, Never>

    /// The page of the read under way.
    var readPage: PageBuffer?

    /// The page of the write under way, how many of its bytes are to go, and how many went.
    var writePage: PageBuffer?
    var writeCount = 0
    var writtenCount = 0

    /// Whether the server has been told that the peer's last byte was read.
    var hasReadEnd = false

    /// Whether the server has ended its bytes.
    var isFinished = false

    init(
        connection: ConnectionID, generation: UInt32, replies: consuming Sender<StreamReply>,
        relay: Task<Void, Never>
    ) {
        self.connection = connection
        self.generation = generation
        self.replies = replies
        self.relay = relay
        readPage = nil
        writePage = nil
    }
}
