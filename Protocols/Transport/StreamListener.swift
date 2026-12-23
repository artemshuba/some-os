import someOS

/// The right to accept the connections of one port, for one life of the network service.
///
/// Each ``accept()`` offers the service the ends of a new stream, and waits until a connection takes them.
/// An accept that is cancelled or runs out leaves its offer standing, and the next one waits on it, so
/// that no connection is lost between them. Letting the listener go closes the port.
public struct StreamListener: ~Copyable, Transferable {
    /// This side's ends of a stream: where its requests go, and where the answers come.
    typealias Ends = Pair<Sender<StreamRequest>, Receiver<StreamReply>>

    /// How long ``next(on:)`` waits before it asks again for the channels of a stream, when there was no
    /// capability left for them.
    private static let shortageWaitNanoseconds: UInt64 = 50_000_000

    /// Where the offers go.
    let offers: Sender<StreamOffer>

    /// This side's ends of the stream offered last, until a connection takes them.
    var offered: Ends?

    /// The listener whose offers go on `offers`, to the network service's ``ListenerGrant``.
    public init(offers: consuming Sender<StreamOffer>) {
        self.offers = offers
        offered = nil
    }

    /// A listener carries the capabilities of its offers, and of the ends of the stream it waits for.
    public static var transferWitness: TransferWitness<Self> {
        TransferWitness { listener, visit in
            Sender<StreamOffer>.transferWitness.visitSlots(listener.offers, visit)
            Ends?.transferWitness.visitSlots(listener.offered, visit)
        }
    }

    /// The next connection of the port.
    public mutating func accept() async throws(StreamError) -> ByteStream {
        let ends = try await standingOffer()
        let reply: StreamReply

        do throws(ChannelError) {
            reply = try await ends.second.receive()
        } catch {
            offered = consume ends
            throw StreamError(error, broken: false)
        }

        return try Self.open(ends, with: reply)
    }

    /// The next connection of the port, or ``StreamError/timedOut`` once `deadline` has come on `clock`.
    public mutating func accept(
        until deadline: ClockInstant, on clock: borrowing MonotonicClock
    ) async throws(StreamError) -> ByteStream {
        let ends = try await standingOffer()
        let reply: StreamReply?

        do throws(ChannelError) {
            reply = try await ends.second.receive(until: deadline, on: clock)
        } catch {
            offered = consume ends
            throw StreamError(error, broken: false)
        }

        guard let reply else {
            offered = consume ends
            throw .timedOut
        }

        return try Self.open(ends, with: reply)
    }

    /// The next connection of the port, for a server that has nothing else to do: nil once the service is gone or
    /// the task was cancelled. A connection that broke while it opened does not close the port. Neither does a
    /// shortage of capabilities, which the streams under way end: this looks again soon, on `clock`.
    public mutating func next(on clock: borrowing MonotonicClock) async -> ByteStream? {
        while true {
            do throws(StreamError) {
                return try await accept()
            } catch {
                switch error {
                case .broken:
                    continue

                case .outOfResources:
                    let end = clock.now().advanced(byNanoseconds: Self.shortageWaitNanoseconds)
                    guard (try? await clock.sleep(until: end)) != nil else { return nil }

                case .closed, .cancelled, .timedOut:
                    return nil
                }
            }
        }
    }

    /// The stream of `ends`, which `reply` says is open.
    private static func open(
        _ ends: consuming Ends, with reply: consuming StreamReply
    ) throws(StreamError) -> ByteStream {
        guard case .opened(let peer) = reply.kind else {
            throw .broken
        }

        return ByteStream(peer: peer, requests: ends.first, replies: ends.second)
    }

    /// The ends of the offer that stands, made and sent if there is none.
    private mutating func standingOffer() async throws(StreamError) -> Ends {
        if let standing = offered.take() {
            return standing
        }

        do throws(ChannelError) {
            let requests = try makeChannel(of: StreamRequest.self, capacity: StreamRequest.capacity)
            let replies = try makeChannel(of: StreamReply.self, capacity: StreamReply.capacity)
            try await offers.send(Pair(requests.second, replies.first))

            return Pair(requests.first, replies.second)
        } catch {
            throw StreamError(error, broken: false)
        }
    }
}
