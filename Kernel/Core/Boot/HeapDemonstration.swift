import Drivers
import Support

/// The boot's proof that Swift allocates in the kernel: a linked list of class instances, an array
/// and a dictionary, a copied array that does not share its storage once changed, and every byte
/// given back when they go.
///
/// It writes four lines after the tick lines, which the boot test requires, and panics instead of
/// the third or the fourth when what it says does not hold.
///
/// - Context: Thread, after `KernelHeap.start(with:)`.
enum HeapDemonstration {
    /// One element of the demonstration's linked list: a class, so each is an object on the heap.
    private final class Node {
        /// The number this node holds.
        let value: Int

        /// The node after this one, or nil at the end.
        let next: Node?

        init(value: Int, next: Node?) {
            self.value = value
            self.next = next
        }
    }

    /// How many nodes, numbers and squares the demonstration makes: 1 to 100, whose sum is 5050.
    private static let elementCount = 100

    /// The number whose square the demonstration prints: any of 1 to ``elementCount``.
    private static let shownSquare = 12

    /// The start of every line the demonstration writes.
    ///
    /// Part of the boot-test interface: the boot test requires the four lines whole, `HEAP_LINES` in
    /// the Makefile. Change them with this text and with the lines' words below.
    private static let lineStart: StaticString = "heap: "

    private static let sharedStorageReason: StaticString = "a copied array shared its storage"
    private static let leakReason: StaticString = "the heap demonstration leaked"

    /// Runs the demonstration and writes its four lines.
    static func run(writingTo console: inout Console) {
        writeRegions(to: &console)

        let bytesBefore = KernelHeap.statistics.bytesInUse
        buildCollections(writingTo: &console)
        copyAnArray(writingTo: &console)

        guard KernelHeap.statistics.bytesInUse == bytesBefore else {
            panic(leakReason)
        }

        console.writeDiagnostic(lineStart)
        console.write("all memory of the demonstration was returned\n")
    }

    /// Writes how many regions the heap has, and their bytes.
    private static func writeRegions(to console: inout Console) {
        let statistics = KernelHeap.statistics
        console.writeDiagnostic(lineStart)
        console.write(decimal: UInt64(statistics.regionCount))
        console.write(statistics.regionCount == 1 ? " region of " : " regions of ")
        console.write(decimal: UInt64(statistics.byteCount))
        console.write(" bytes\n")
    }

    /// Builds the list, the array and the dictionary, and writes what they hold. All three are gone
    /// when it returns. `@inline(never)` keeps them inside this call, so the leak check after it
    /// sees their memory returned.
    @inline(never)
    private static func buildCollections(writingTo console: inout Console) {
        var list: Node? = nil

        for value in (1...elementCount).reversed() {
            list = Node(value: value, next: list)
        }

        let numbers = Array(1...elementCount)
        var squares: [Int: Int] = [:]

        for number in numbers {
            squares[number] = number * number
        }

        console.writeDiagnostic(lineStart)
        console.write("list sum ")
        console.write(decimal: UInt64(sum(of: list)))
        console.write(", array count ")
        console.write(decimal: UInt64(numbers.count))
        console.write(", squares[")
        console.write(decimal: UInt64(shownSquare))
        console.write("] = ")
        console.write(decimal: UInt64(squares[shownSquare] ?? 0))
        console.write("\n")
    }

    /// Copies an array, changes the copy, and checks that the original kept its values: the copy
    /// shares storage until it is changed, then gets its own.
    @inline(never)
    private static func copyAnArray(writingTo console: inout Console) {
        let original = Array(1...elementCount)
        var copy = original
        copy[0] = 0

        guard original[0] == 1, copy[0] == 0 else {
            panic(sharedStorageReason)
        }

        console.writeDiagnostic(lineStart)
        console.write("a changed copy left its original alone\n")
    }

    /// The sum of the values of the list that starts at `first`.
    private static func sum(of first: Node?) -> Int {
        var total = 0
        var node = first

        while let current = node {
            total += current.value
            node = current.next
        }

        return total
    }
}
