import SwiftOS

/// The first typed domain: sums numbers in child tasks and writes one line to its console.
///
/// Everything it makes, the numbers' array, its tasks and the line, lives in its own heap, and its
/// tasks run on its own thread; the kernel checks both and says so.
public enum Greeter: DomainProgram {
    public static let name: StaticString = "greeter"

    /// How many numbers it sums, 1 to this: their array is 4 KiB of its heap.
    public static let numberCount = 512

    /// How many child tasks sum a part each.
    public static let partCount = 4

    public static func run(_ console: borrowing Console) async {
        let numbers = Array(1...numberCount)
        let partLength = numberCount / partCount

        let sum = await withTaskGroup(of: Int.self) { group in
            for part in 0..<partCount {
                group.addTask { numbers[part * partLength..<(part + 1) * partLength].reduce(0, +) }
            }

            var total = 0

            for await partial in group {
                total += partial
            }

            return total
        }

        await console.write("hello from a typed domain: \(numberCount) numbers summed to \(sum) in \(partCount) tasks")
    }
}
