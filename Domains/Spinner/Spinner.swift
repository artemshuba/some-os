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

    /// The most steps of one round, 2^20: about a millisecond of the CPU, so that most ticks preempt a
    /// round, which then returns through the frame it saved on its stack before the tick.
    private static let roundSteps: UInt64 = 1_048_576

    /// Steps from the seed until the step comes back to it, then says how many steps that took: 2^64
    /// steps, centuries of the CPU, so it ends only when the kernel stops the domain.
    ///
    /// The line is what keeps the loop: Swift may drop a loop whose work nobody sees, however long
    /// it would run, and the compiler cannot count these steps without taking them. The steps come
    /// in rounds, each a call that returns through its frame: a tick that preempted a round and gave
    /// the CPU to other domains must hand the domain back its own stack, or that return fails.
    public static func run(_ grant: borrowing SpinnerGrant) async {
        var state = grant.seed
        var steps: UInt64 = 0

        repeat {
            steps &+= spinRound(&state, toward: grant.seed)
        } while state != grant.seed

        await grant.console.write("came back to its seed after \(steps) steps")
    }

    /// Steps `state` until it is `seed` or ``roundSteps`` steps were taken; returns how many were.
    @inline(never)
    private static func spinRound(_ state: inout UInt64, toward seed: UInt64) -> UInt64 {
        var steps: UInt64 = 0

        repeat {
            state = step(state)
            steps &+= 1
        } while state != seed && steps < roundSteps

        return steps
    }

    /// The value after `value`: a call, so that a round keeps a frame on its stack.
    @inline(never)
    private static func step(_ value: UInt64) -> UInt64 {
        value &* multiplier &+ increment
    }
}
