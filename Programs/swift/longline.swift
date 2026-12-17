/// Prints one unfinished line longer than two of the runtime's buffers, so it waits for room in its
/// console several times.
///
/// `ApplicationsDemonstration` expects these bytes. Change both together.
@main
struct LongLine {
    /// The numbers below this take 2290 bytes with their commas; the runtime's buffer holds 1024.
    private static let numberCount = 600

    static func main() {
        for number in 0..<numberCount {
            print(number, terminator: ",")
        }
    }
}
