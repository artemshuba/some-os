import Synchronization

/// Whether the one ``BootAuthority`` of this boot has been taken. Set once, by the first
/// ``BootAuthority/takeOnce()``, and never cleared.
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

    private init() {
        earlyConsole = EarlyConsoleGrant()
    }

    /// The boot authority, the first time this is called; nil every time after.
    ///
    /// The flag is compared and exchanged in one atomic step, so two callers can never both get a
    /// value. A nil means some other code took the authority first: the kernel's own wiring is
    /// wrong, and the caller panics.
    ///
    /// - Important: Whoever calls this first holds every right to the machine. Inside the kernel
    ///   that is `kernelMain`: `make lint` allows the call in its file only, besides this file and
    ///   the host test.
    /// - Context: Early boot. Called by `kernelMain` and by nothing else.
    public static func takeOnce() -> BootAuthority? {
        let (wasFirst, _) = wasTaken.compareExchange(
            expected: false,
            desired: true,
            ordering: .sequentiallyConsistent
        )

        return wasFirst ? BootAuthority() : nil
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
