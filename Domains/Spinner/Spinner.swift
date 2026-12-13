import SwiftOS

/// A typed domain that never awaits: it steps a counter for as long as it runs, which only a
/// preemption lets anything else share, and only a stop ends.
public enum Spinner: DomainProgram {
    public static let name: StaticString = "spinner"

    /// The multiplier of the step, Knuth's for MMIX: with ``increment`` the step visits every value
    /// of 64 bits before it comes back to the first (The Art of Computer Programming, vol. 2, 3.2.1).
    private static let multiplier: UInt64 = 6_364_136_223_846_793_005

    /// The increment of the step: odd, as a full period needs.
    private static let increment: UInt64 = 1_442_695_040_888_963_407

    /// Steps from the seed until the step comes back to it, then says how many steps that took: 2^64
    /// steps, centuries of the CPU, so it ends only when the kernel stops the domain.
    ///
    /// The line is what keeps the loop: Swift may drop a loop whose work nobody sees, however long
    /// it would run, and the compiler cannot count these steps without taking them.
    public static func run(_ grant: borrowing SpinnerGrant) async {
        var state = grant.seed
        var steps: UInt64 = 0

        repeat {
            state = state &* multiplier &+ increment
            steps &+= 1
        } while state != grant.seed

        await grant.console.write("came back to its seed after \(steps) steps")
    }
}
