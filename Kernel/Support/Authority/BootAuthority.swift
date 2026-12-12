import Synchronization

/// Whether the one ``BootAuthority`` of this boot has been taken. Set once, by the first
/// ``BootAuthority/takeOnce()``, and never cleared.
///
/// An `Atomic` because that is Swift 6's safe way to hold a mutable global, with no `unsafe`. It is
/// used through `load` and `store` only, which compile to plain loads and stores.
private let wasTaken = Atomic<Bool>(false)

/// The right to everything the machine has, as it exists once, when the kernel starts.
///
/// The single source of the kernel's authority over hardware. Each stored property is the right to
/// bring up one part of the machine, and the bottom layer's entry points consume them, so each part
/// is brought up once: opening the early console twice needs two ``EarlyConsoleGrant``s, and moving
/// the one grant out of the authority a second time is the compile error "consumed more than once".
/// Nothing outside this file can make any of these values, because every initializer here is
/// private or file-private.
///
/// `@frozen` is what lets another module move one property out and leave the others, as
/// `EarlyConsole.open(authority.earlyConsole)` does in `Core`; without it the compiler allows that
/// only inside this module.
@frozen
public struct BootAuthority: ~Copyable {
    /// The right to open the console the kernel uses before it has read the device tree.
    public var earlyConsole: EarlyConsoleGrant

    /// The right to hand out the devices the device tree describes.
    public var devices: DeviceGrant

    /// The right to run the CPU's timer.
    public var timer: TimerGrant

    /// The right to adopt the machine's memory.
    public var memory: MemoryGrant

    private init() {
        earlyConsole = EarlyConsoleGrant()
        devices = DeviceGrant()
        timer = TimerGrant()
        memory = MemoryGrant()
    }

    /// The boot authority, the first time this is called; nil every time after.
    ///
    /// A nil means some other code took the authority first: the kernel's own wiring is wrong, and
    /// the caller panics.
    ///
    /// The flag is loaded and then stored, two plain accesses, not compared and exchanged in one
    /// step. That is valid because `kernelMain` calls this once, on the one CPU that runs, before
    /// interrupts are first unmasked: nothing can run between the load and the store. A
    /// compare-and-exchange would compile to a Load-Exclusive/Store-Exclusive pair, which the
    /// architecture guarantees only on Normal, Write-Back, Shareable memory (Arm DDI 0487 M.d,
    /// B2.12.2); with the MMU off every data access is to Device memory (D8.2.12.1), where the pair
    /// may abort, fault or do nothing. `make test-no-exclusives` checks the kernel holds none. Once
    /// there is an MMU and a second CPU, this becomes a compare-and-exchange.
    ///
    /// - Important: Whoever calls this first holds every right to the machine. Inside the kernel
    ///   that is `kernelMain`: `make lint` allows the call in its file only, besides this file and
    ///   the host test.
    /// - Context: Early boot, with interrupts masked. Called by `kernelMain` and by nothing else.
    public static func takeOnce() -> BootAuthority? {
        guard !wasTaken.load(ordering: .relaxed) else {
            return nil
        }

        wasTaken.store(true, ordering: .relaxed)
        return BootAuthority()
    }
}

/// The right to open the early console, once. See ``BootAuthority``.
///
/// It lives in this file, and not in one of its own, because its initializer is file-private: only
/// ``BootAuthority`` can make one, and a forged grant is the compile error "initializer is
/// inaccessible due to 'fileprivate' protection level".
public struct EarlyConsoleGrant: ~Copyable {
    fileprivate init() {}
}

/// The right to make the one inventory of the devices the device tree describes. See
/// ``BootAuthority``.
///
/// The inventory is where every claimed device comes from, so a second inventory would hand out
/// every device a second time. Making it consumes this grant, and the authority holds one. It lives
/// in this file for the same reason as ``EarlyConsoleGrant``: its initializer is file-private.
public struct DeviceGrant: ~Copyable {
    fileprivate init() {}
}

/// The right to run the CPU's own timer, once. See ``BootAuthority``.
///
/// The timer is part of the CPU, not a node the inventory hands out, so its right comes straight
/// from the authority: taking the timer consumes this grant, and the authority holds one. It lives
/// in this file for the same reason as ``EarlyConsoleGrant``: its initializer is file-private.
public struct TimerGrant: ~Copyable {
    fileprivate init() {}
}

/// The right to adopt the machine's memory, once. See ``BootAuthority``.
///
/// Adopting memory makes the kernel the owner of its address space and of every free page frame,
/// so a second adoption would hand the same frames out twice. It consumes this grant, and the
/// authority holds one. It lives in this file for the same reason as ``EarlyConsoleGrant``: its
/// initializer is file-private.
public struct MemoryGrant: ~Copyable {
    fileprivate init() {}
}
