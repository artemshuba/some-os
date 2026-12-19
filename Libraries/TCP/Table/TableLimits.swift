/// How many connections a table holds. Its memory is taken once, when it is made.
public struct TableLimits: Equatable, Sendable {
    /// What each connection holds and how long it waits.
    public let connection: ConnectionLimits

    /// How many connections there can be, each with its buffers.
    public let connectionCount: Int

    /// How many of them may wait for the peer to answer the SYN. Anyone can open those in another's name.
    public let halfOpenCount: Int

    /// How many closed connections are remembered, without buffers, to answer late segments.
    public let timeWaitCount: Int

    /// How many answers to segments without a connection wait to be sent.
    public let answerCount: Int

    /// These limits, or nil when one is zero or negative, when there can be more half-open connections
    /// than connections, or when there are too many to number.
    public init?(
        connection: ConnectionLimits, connectionCount: Int = 8, halfOpenCount: Int = 4, timeWaitCount: Int = 256,
        answerCount: Int = 8
    ) {
        guard connectionCount > 0, connectionCount <= Int(Int32.max), halfOpenCount > 0,
            halfOpenCount <= connectionCount, timeWaitCount > 0, timeWaitCount <= Int(Int32.max), answerCount > 0
        else {
            return nil
        }

        self.connection = connection
        self.connectionCount = connectionCount
        self.halfOpenCount = halfOpenCount
        self.timeWaitCount = timeWaitCount
        self.answerCount = answerCount
    }
}
