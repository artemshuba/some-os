import Transport
import someOS

/// The system's web server: answers each HTTP/1.1 request with one response, and closes the connection
/// (``SiteSession``). It serves the newest revision published in the store, which it can only read, or the site
/// it was built with when there is none (``RevisionShelf``).
///
/// It serves one listener after another, one for each life of the network service, until no more
/// come. Each connection is served in a task of its own, so a slow client holds up only its own.
public enum StaticSite: DomainProgram {
    public static let name: StaticString = "static site"

    /// How many connections it serves at once.
    public static let connectionLimit = 8

    /// How many pages one read of the store takes at most: the manifest is one object, and a file comes a piece
    /// at a time, each of 16 blocks of 4 KiB with what the store keeps beside it.
    public static let readPages = 16

    /// 640 KiB. Responses may use two revisions at once, whose manifests take some 110 KiB each at the limits of
    /// the format, and the object that a manifest is decoded from takes another 64 KiB meanwhile.
    public static let heapPageCount = 160

    /// How many slots one connection costs the server at most: the four ends of its stream's channels and a page
    /// the stream kept, while a read of the store holds both ends of its answer's channel and a buffer.
    private static let slotsPerConnection = 8

    /// How many slots the server costs beside its connections: the ends of the stream it offers for the next one,
    /// both ends of the shelf's baton, a second allowance for the sessions and one for the shelf, and the two
    /// senders that only the test build duplicates.
    private static let ownSlots = 10

    /// How many slots the server needs to serve all its connections at once.
    public static var slotLimit: Int { ownSlots + connectionLimit * slotsPerConnection }

    public static func run(_ grant: borrowing StaticSiteGrant) async {
        guard let clock = try? await grant.clocks.receive() else {
            return
        }

        let rights = try? await grant.storage.receive()

        guard let tools = try? SiteTools(grant: grant, clock: clock, rights: rights) else {
            return
        }

        await tools.shelf?.start()

        await withDiscardingTaskGroup { group in
            if let shelf = tools.shelf {
                group.addTask { await shelf.follow() }
            }

            while var listener = try? await grant.listeners.receive() {
                await serve(&listener, tools: tools)
            }

            group.cancelAll()
        }

        #if SITE_TEST
            // Keep a server deadline on the shared clock as the network service ends.
            try? await tools.clock.sleep(until: tools.deadline(after: 250_000_000))
        #endif
    }

    /// Accepts the connections of `listener` until its service is gone, and serves each in a task of its
    /// own. Returns once all of them are over.
    ///
    /// The session of a client that left goes on until the store has answered it, while the connection's place is
    /// free for the next client. So this counts the sessions itself: what the server may hold is enough for
    /// ``connectionLimit`` of them, and a client that comes meanwhile waits for one to end.
    private static func serve(_ listener: inout StreamListener, tools: SiteTools) async {
        await withTaskGroup(of: Void.self) { group in
            var sessionCount = 0

            while true {
                if sessionCount == connectionLimit {
                    _ = await group.next()
                    sessionCount -= 1
                }

                guard let stream = await listener.next(on: tools.clock) else { return }

                let session = SiteSession(stream, tools: tools)
                group.addTask { await session.run() }
                sessionCount += 1
            }
        }
    }
}
