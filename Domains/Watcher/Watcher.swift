import SwiftOS

/// A typed domain that waits on a channel whose sender's domain faults: the fault must end its wait
/// with ``ChannelError/closed``, as any end of that domain would.
public enum Watcher: DomainProgram {
    public static let name: StaticString = "watcher"

    public static func run(_ grant: borrowing WatcherGrant) async {
        do throws(ChannelError) {
            _ = try await grant.peer.receive()
            await grant.console.write("received a number nobody sent")
        } catch {
            await grant.console.write(
                error == .closed
                    ? "its channel closed when the domain holding the sender faulted"
                    : "its wait ended for another reason")
        }
    }
}
