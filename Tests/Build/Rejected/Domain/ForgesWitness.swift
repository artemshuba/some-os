// expect-error: 'TransferWitness<Value>' initializer is inaccessible due to 'package' protection level
import SwiftOS

/// A capability-holding message that writes its own proof of transferability, to hide the console
/// it carries from the kernel.
struct Smuggled: ~Copyable, Transferable {
    let console: Console

    static var transferWitness: TransferWitness<Self> {
        TransferWitness { _, _ in }
    }
}
