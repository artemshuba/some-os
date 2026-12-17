/// Grows an array, sums it and prints a string made from both: Swift that needs a heap, written as
/// anywhere else.
///
/// `ApplicationsDemonstration` expects these bytes. Change both together.
@main
struct Statistics {
    static func main() {
        var numbers: [Int] = []
        for number in 1...1000 {
            numbers.append(number)
        }

        let sum = numbers.reduce(0, +)
        let message = "Count: \(numbers.count), sum: \(sum)"
        print(message)
    }
}
