/// Makes and drops objects whose bytes come to several times what its box may hold, keeping a few
/// alive, so it ends well only when memory given back is given out again.
///
/// `ApplicationsDemonstration` expects these bytes. Change both together.
@main
struct Objects {
    /// How many samples have ended.
    final class Tally {
        var endedCount = 0
    }

    /// An object with storage of its own, whose size follows its number.
    final class Sample {
        /// The most numbers a sample holds.
        private static let largestCount = 512

        private let number: Int
        private let numbers: [Int]
        private let tally: Tally

        /// Whether every number is as the initializer left it.
        var isIntact: Bool {
            numbers.count == Self.count(for: number) && numbers.allSatisfy { $0 == number }
        }

        init(number: Int, tally: Tally) {
            self.number = number
            self.numbers = Array(repeating: number, count: Self.count(for: number))
            self.tally = tally
        }

        deinit {
            tally.endedCount += 1
        }

        /// How many numbers the sample `number` holds: scattered from 1 to ``largestCount``.
        private static func count(for number: Int) -> Int {
            number * 37 % largestCount + 1
        }
    }

    /// How many objects the program makes. Their storage takes about 4 MB, and a box holds 256 KiB.
    private static let objectCount = 2000

    /// How many objects live at once.
    private static let liveCount = 16

    static func main() {
        let tally = Tally()
        var live: [Sample?] = Array(repeating: nil, count: liveCount)
        var damagedCount = 0

        for number in 0..<objectCount {
            // The steps between the slots change, so blocks go back in another order than they came.
            let slot = number * (number + 1) / 2 % liveCount

            if let sample = live[slot], !sample.isIntact {
                damagedCount += 1
            }

            live[slot] = Sample(number: number, tally: tally)
        }

        let keptCount = objectCount - tally.endedCount
        live.removeAll()
        print("Objects: \(objectCount) made, \(keptCount) kept,", terminator: " ")
        print("\(tally.endedCount) ended, \(damagedCount) damaged")
    }
}
