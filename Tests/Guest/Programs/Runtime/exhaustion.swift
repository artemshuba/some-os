/// Makes objects and keeps them all until its box has no memory left, where Swift's runtime stops it.
///
/// `ApplicationsDemonstration` expects this end. Change both together.
@main
struct Exhaustion {
    /// An object that keeps the one made before it.
    final class Link {
        let number: Int
        private let previous: Link?

        init(number: Int, previous: Link?) {
            self.number = number
            self.previous = previous
        }
    }

    /// More links than any box can hold: each takes 48 bytes with its header, and a box has 256 KiB.
    private static let linkLimit = 10_000

    static func main() {
        print("filling")
        var last: Link? = nil

        for number in 0..<linkLimit {
            last = Link(number: number, previous: last)
        }

        print("never filled: \(last?.number ?? 0)")
    }
}
