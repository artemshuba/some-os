import SwiftOS

/// The first typed domain: sums numbers in child tasks, which add their parts to an actor, and writes
/// one line to its console.
///
/// Everything it makes, the numbers' array, its tasks, the actor and the line, lives in its own
/// heap, and its jobs, the actor's included, run on its own thread; the kernel checks both and says
/// so.
public enum Greeter: DomainProgram {
    public static let name: StaticString = "greeter"

    /// How many numbers it sums, 1 to this: their array is 4 KiB of its heap.
    public static let numberCount = 512

    /// How many child tasks sum a part each.
    public static let partCount = 4

    public static func run(_ console: borrowing Console) async {
        let numbers = Array(1...numberCount)
        let partLength = numberCount / partCount

        let tally = Tally()

        await withTaskGroup(of: Void.self) { group in
            for part in 0..<partCount {
                group.addTask {
                    await tally.add(numbers[part * partLength..<(part + 1) * partLength].reduce(0, +))
                }
            }
        }

        let sum = await tally.total

        await console.write("hello from a typed domain: \(numberCount) numbers summed to \(sum) in \(partCount) tasks")
    }
}
