import Transport
import someOS

/// The echo service (RFC 862) on TCP, as a server of the network service: each connection gets back
/// what it sent, and is closed once its peer has closed.
///
/// It serves one listener after another, one for each life of the network service, until no more come.
public enum StreamEcho: DomainProgram {
    public static let name: StaticString = "stream echo"

    public static func run(_ grant: borrowing StreamEchoGrant) async {
        guard let pages = try? EchoPages(grant.allowance) else {
            return
        }

        while var listener = try? await grant.listeners.receive() {
            await serve(&listener, pages: pages)
        }
    }

    /// Accepts the connections of `listener` until its service is gone, and echoes each in a task of its
    /// own. Returns once all of them are over.
    private static func serve(_ listener: inout StreamListener, pages: EchoPages) async {
        await withDiscardingTaskGroup { group in
            while let stream = try? await listener.accept() {
                let session = EchoSession(stream, pages: pages)
                group.addTask { await session.run() }
            }
        }
    }
}
