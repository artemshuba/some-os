import Drivers
import Ping
import Pong
import Support
import SwiftOS

/// The boot's proof that typed domains talk over typed channels, and that capabilities move.
///
/// The kernel makes ping's and pong's channels and grants: ping gets its console, a receiver on
/// which the kernel has sent it a console for pong, the request channel's sender and a channel to
/// hand pong that console; pong gets the other ends and no console. Ping hands pong the console,
/// makes its round trips, and checks a cancelled wait; pong answers, and writes on the console it
/// was handed. Then the kernel says how each ended, and whether every slot closed, no job was left
/// or reached either after its end, pong's arena ended empty, and ping's held the task it left
/// waiting, which the kernel forgot.
///
/// - Context: Thread, after `Scheduler.start()` and `KernelExecutor.start()`.
enum ChannelDemonstration {
    /// The start of every line about one typed domain, as ``TypedDomainDemonstration``'s.
    private static let lineStart = TypedDomainDemonstration.lineStart

    private static let handOffFailedReason: StaticString = "the kernel could not send ping a console for pong"

    /// Runs ping and pong, writes their lines, their endings and what the kernel saw.
    static func run(writingTo console: inout Drivers.Console) {
        let openSlotsBefore = DomainRegistry.openSlotCount
        let ping = TypedDomain(name: Ping.name)
        let pong = TypedDomain(name: Pong.name)
        let pingChannel = ConsoleChannel(name: Ping.name)
        let pongChannel = ConsoleChannel(name: Pong.name)

        // The channels between them, each end held by the domain it is granted to.
        let requests = DomainServices.makeChannel(
            of: Pair<Int, Sender<Int>>.self, capacity: Ping.requestCapacity, senderHeldBy: ping.holder,
            receiverHeldBy: pong.holder)
        let handoff = DomainServices.makeChannel(
            of: SwiftOS.Console.self, capacity: 1, senderHeldBy: ping.holder, receiverHeldBy: pong.holder)

        ping.start(
            Ping.self,
            granting: PingGrant(
                console: DomainServices.mintConsole(writingTo: pingChannel, heldBy: ping.holder),
                consoles: consoles(heldBy: ping.holder, carrying: pongChannel), requests: requests.first,
                handoff: handoff.first))
        pong.start(Pong.self, granting: PongGrant(requests: requests.second, consoles: handoff.second))

        pingChannel.drain(into: &console, lineStart: lineStart)
        pongChannel.drain(into: &console, lineStart: lineStart)
        writeEnding(of: ping, to: &console)
        writeEnding(of: pong, to: &console)

        let gaveAllBack =
            DomainRegistry.openSlotCount == openSlotsBefore && pong.arenaBytesAtEnd == 0 && ping.arenaBytesAtEnd > 0
            && ping.droppedJobCount + pong.droppedJobCount + ping.lateJobCount + pong.lateJobCount == 0
        console.write(
            gaveAllBack
                ? "SwiftOS: domains ping and pong: every capability closed, no job left or woken late, and the task ping left waiting forgotten with its heap\n"
                : "SwiftOS: domains ping and pong: something was not given back, or a task was woken after its domain\n"
        )
    }

    /// A receiver held by `holder` on which the kernel has sent one console, writing to `channel`; the
    /// kernel's sender is closed when this returns.
    private static func consoles(heldBy holder: SlotHolder, carrying channel: ConsoleChannel) -> Receiver<
        SwiftOS.Console
    > {
        let consoles = DomainServices.makeChannel(
            of: SwiftOS.Console.self, capacity: 1, senderHeldBy: .kernel, receiverHeldBy: holder)
        let sender = consoles.first

        guard sender.sendWithoutWaiting(DomainServices.mintConsole(writingTo: channel, heldBy: .kernel)) else {
            panic(handOffFailedReason)
        }

        return consoles.second
    }

    /// Joins `domain` and writes how it ended.
    private static func writeEnding(of domain: TypedDomain, to console: inout Drivers.Console) {
        let ending = domain.join()
        console.write(lineStart)
        console.write(domain.name)
        console.write(": ")
        ending.write(to: &console)
        console.write("\n")
    }
}
