import Store
import Transport
import someOS

/// The publisher of the system's web site: takes a site from the host over TCP and makes it the next revision in
/// the store, goes back to an earlier revision, or says which one the site is at.
///
/// A client sends one request (`SiteFormat`), ends its side and gets one line (``PublisherAnswer``). The web server
/// reads what is published here, and can change none of it. Whoever reaches the port may publish: the machine
/// forwards it from the host's loopback interface alone.
public enum SitePublisher: DomainProgram {
    public static let name: StaticString = "site publisher"

    /// 768 KiB. At the limits of the format the list that comes takes some 60 KiB in memory and the manifest of the
    /// revision before 110 KiB, and the manifest that is written goes through an encoder that grows to 64 KiB.
    public static let heapPageCount = 192

    /// How many connections the publisher serves at once: one that publishes, and one that is told so.
    public static let connectionLimit = 2

    /// How many pages it needs beside those of its streams: a run of a file's bytes and a copy of it. A manifest,
    /// which takes no more, is read before them and written after them.
    public static var storePages: Int { 2 * SiteUpdate.runPages }

    public static func run(_ grant: borrowing SitePublisherGrant) async {
        guard let clock = try? await grant.clocks.receive(), let rights = try? await grant.storage.receive(),
            let allowance = try? grant.allowance.duplicate()
        else {
            return
        }

        let desk = PublisherDesk(rights: rights)
        let tools = PublisherTools(allowance: allowance, clock: clock, desk: desk)
        await desk.start()

        await withDiscardingTaskGroup { group in
            group.addTask { await desk.follow() }

            while var listener = try? await grant.listeners.receive() {
                await serve(&listener, tools: tools)
            }

            group.cancelAll()
        }
    }

    /// Accepts the connections of `listener` until its service is gone, and serves each in a task of its own.
    /// Returns once all of them are over.
    private static func serve(_ listener: inout StreamListener, tools: PublisherTools) async {
        await withDiscardingTaskGroup { group in
            while let stream = await listener.next(on: tools.clock) {
                let session = PublisherSession(stream, tools: tools)
                group.addTask { await session.run() }
            }
        }
    }
}
