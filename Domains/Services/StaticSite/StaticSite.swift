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

    /// How many pages one read of the store takes at most: the manifest is one object, and a file comes a piece
    /// at a time, each of 16 blocks of 4 KiB with what the store keeps beside it.
    public static let readPages = 16

    /// How many slots one connection costs the server at most: the four ends of its stream's channels and a page
    /// the stream kept, while a read of the store holds both ends of its answer's channel and a buffer.
    private static let slotsPerConnection = 8

    /// How many slots the server costs beside its connections: the ends of the stream it offers for the next one,
    /// both ends of the shelf's baton, a second allowance for the sessions and one for the shelf, and the two
    /// senders that only the test build duplicates.
    private static let ownSlots = 10

    /// How long the server waits before it asks again for the channels of the next connection, when it had no
    /// capability left for them.
    private static let shortageWaitNanoseconds: UInt64 = 50_000_000

    /// How many slots the server needs to serve `connectionCount` connections at once.
    public static func slotLimit(forConnections connectionCount: Int) -> Int {
        ownSlots + connectionCount * slotsPerConnection
    }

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
    }

    /// Accepts the connections of `listener` until its service is gone, and serves each in a task of its
    /// own. Returns once all of them are over.
    private static func serve(_ listener: inout StreamListener, tools: SiteTools) async {
        await withDiscardingTaskGroup { group in
            while let stream = await nextStream(of: &listener, tools: tools) {
                let session = SiteSession(stream, tools: tools)
                group.addTask { await session.run() }
            }
        }
    }

    /// The next connection of `listener`; nil once its service is gone. A connection that broke while it opened,
    /// or a shortage that the responses under way will end, does not close the port.
    private static func nextStream(of listener: inout StreamListener, tools: SiteTools) async -> ByteStream? {
        while true {
            do throws(StreamError) {
                return try await listener.accept()
            } catch {
                switch error {
                case .broken:
                    continue

                case .outOfResources:
                    let end = tools.deadline(after: shortageWaitNanoseconds)
                    guard (try? await tools.clock.sleep(until: end)) != nil else { return nil }

                case .closed, .cancelled, .timedOut:
                    return nil
                }
            }
        }
    }
}
