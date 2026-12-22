import TCP
import Transport
import someOS

/// The TCP connections of the service, and the streams of the servers that accepted them.
///
/// A server listens on a port through a ``ListenerGrant``. The offers of each listener and the requests
/// of each stream reach the main task through a relay task of their own, and their events carry a
/// number, so that one that comes late finds nothing. The main task answers without waiting: a stream's
/// answers always have room, and a server that lets them pile up loses its stream.
struct Streams {
    /// The connections.
    var table: ConnectionTable

    /// Where the relays send their events.
    private let sink: EventSink

    /// The stream of each place of the table, and how many streams have had the place.
    var seats: [StreamSeat?]
    private var generations: [UInt32]

    private var listeners: [ListenerSeat] = []

    /// The number of the last listener.
    private var lastSerial: UInt32 = 0

    /// The relays that were cancelled, and may not have ended yet.
    private var retired: [Task<Void, Never>] = []

    /// The streams of `table`, whose relays send to `sink`.
    init(table: consuming ConnectionTable, sink: EventSink) {
        let count = table.limits.connectionCount

        self.table = table
        self.sink = sink
        seats = Array(repeating: nil, count: count)
        generations = Array(repeating: 0, count: count)
    }

    // MARK: - Listeners

    /// Has the port of `grant` take connections for its server, in place of any listener it had. The
    /// port's limit is no more than the table holds.
    mutating func register(_ grant: consuming ListenerGrant) {
        let port = grant.port
        let limit = min(max(grant.connectionLimit, 0), table.limits.connectionCount)

        // The offer that stood goes with the old listener, and its server finds the service gone.
        if let index = listeners.firstIndex(where: { $0.port == port }) {
            retire(listeners.remove(at: index).relay)
        }

        lastSerial &+= 1
        let relay = OfferRelay(serial: lastSerial, offers: grant.offers, sink: sink)
        listeners.append(ListenerSeat(port: port, serial: lastSerial, relay: Task { await relay.listen() }))
        table.listen(on: port, connectionLimit: limit)
    }

    /// Keeps `offer` of the listener `serial` until a connection takes it. A listener has one offer at a
    /// time, and one more is dropped.
    mutating func take(_ offer: consuming StreamOffer, from serial: UInt32) {
        guard let listener = listeners.first(where: { $0.serial == serial }) else {
            return
        }

        if let standing = listener.offer.take() {
            listener.offer = .some(standing)
            return
        }

        listener.offer = .some(offer)
        bind(listener)
    }

    /// Has the port of the listener `serial` take no more connections, and resets those nobody accepted.
    mutating func closeListener(_ serial: UInt32) {
        guard let index = listeners.firstIndex(where: { $0.serial == serial }) else {
            return
        }

        let listener = listeners.remove(at: index)
        retire(listener.relay)
        table.stopListening(on: listener.port)
    }

    // MARK: - Changes

    /// Gives the offers that wait the connections that wait, and has every stream whose connection has
    /// changed take what came or what there is room for.
    mutating func serveChanges() {
        for listener in listeners {
            bind(listener)
        }

        while let id = table.nextChange() {
            serve(id)
        }
    }

    /// ``ConnectionTable/nextDestination(now:)``, after the streams of the connections that changed while
    /// it looked, which may have ended without a segment.
    mutating func nextDestination(now: TransportInstant) -> UInt32? {
        while true {
            let destination = table.nextDestination(now: now)

            guard let id = table.nextChange() else {
                return destination
            }

            serve(id)
        }
    }

    // MARK: - Relays

    /// Waits for the relays that were cancelled.
    mutating func awaitRetired() async {
        for relay in retired {
            await relay.value
        }

        retired.removeAll(keepingCapacity: true)
    }

    /// Cancels every relay and waits for it, at the end of the service. The servers find their streams
    /// and listeners closed.
    mutating func end() async {
        for listener in listeners {
            retire(listener.relay)
        }

        listeners.removeAll()

        for place in seats.indices {
            if let seat = seats[place] {
                retire(seat.relay)
                seats[place] = nil
            }
        }

        await awaitRetired()
    }

    /// Cancels `relay`, which ends soon after.
    mutating func retire(_ relay: Task<Void, Never>) {
        relay.cancel()
        retired.append(relay)
    }

    // MARK: - Opening

    /// Opens a stream for the offer of `listener` with each connection to its port that waits.
    private mutating func bind(_ listener: ListenerSeat) {
        while let offer = listener.offer.take() {
            guard let id = table.accept(on: listener.port) else {
                listener.offer = .some(offer)
                return
            }

            open(id, with: offer)
        }
    }

    /// Gives the connection `id` the stream of `offer`, and tells its server so.
    private mutating func open(_ id: ConnectionID, with offer: consuming StreamOffer) {
        let requests = offer.first
        let replies = offer.second
        let endpoint = table.remoteEndpoint(of: id)
        let peer = StreamPeer(address: endpoint.address, port: endpoint.port)

        // The server is gone, or broke the rules: nobody will read the connection.
        guard replies.offer(StreamReply(.opened(peer))) else {
            table.abort(id)
            table.release(id)
            return
        }

        generations[id.place] &+= 1
        let tag = StreamTag(place: id.place, generation: generations[id.place])
        let relay = RequestRelay(tag: tag, requests: requests, sink: sink)
        seats[id.place] = StreamSeat(
            connection: id, generation: tag.generation, replies: replies, relay: Task { await relay.listen() })
    }
}
