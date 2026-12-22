import Transport
import someOS

/// The system's web server: answers each HTTP/1.1 request for the built-in site with one response,
/// and closes the connection (``SiteSession``).
///
/// It serves one listener after another, one for each life of the network service, until no more
/// come. Each connection is served in a task of its own, so a slow client holds up only its own.
public enum StaticSite: DomainProgram {
    public static let name: StaticString = "static site"

    public static func run(_ grant: borrowing StaticSiteGrant) async {
        guard let clock = try? await grant.clocks.receive(),
            let tools = try? SiteTools(grant: grant, clock: clock)
        else {
            return
        }

        while var listener = try? await grant.listeners.receive() {
            await serve(&listener, tools: tools)
        }
    }

    /// Accepts the connections of `listener` until its service is gone, and serves each in a task of its
    /// own. Returns once all of them are over.
    private static func serve(_ listener: inout StreamListener, tools: SiteTools) async {
        await withDiscardingTaskGroup { group in
            while let stream = try? await listener.accept() {
                let session = SiteSession(stream, tools: tools)
                group.addTask { await session.run() }
            }
        }
    }
}
