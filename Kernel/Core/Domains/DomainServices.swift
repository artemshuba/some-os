import SwiftOS

/// What typed domains' capabilities do in the kernel: SwiftOS's ``KernelServices``.
///
/// A capability holds a slot number; the slot, in ``DomainRegistry``, holds what the capability
/// reaches and which domain holds it. When that domain ends, its slots close.
///
/// A class to be SwiftOS's services; it has no state of its own.
///
/// - Context: Thread.
final class DomainServices: KernelServices, Sendable {
    private static let closedSlotReason: StaticString = "a typed domain used a closed console"

    /// The services every domain's capabilities use.
    static let shared = DomainServices()

    /// Installs the services in SwiftOS, before the first domain starts; later calls change nothing.
    static func install() {
        KernelLink.install(shared)
    }

    /// A console capability for `holder`, whose lines go to `channel`.
    static func mintConsole(writingTo channel: ConsoleChannel, heldBy holder: TypedDomain) -> SwiftOS.Console {
        SwiftOS.Console(slot: DomainRegistry.addConsoleSlot(writingTo: channel, heldBy: holder))
    }

    func write(_ line: String, toConsole slot: Int) {
        TypedDomain.asKernel {
            guard let channel = DomainRegistry.channel(ofConsoleSlot: slot) else {
                panic(Self.closedSlotReason)
            }

            channel.write(LineBytes(line))
        }
    }
}
